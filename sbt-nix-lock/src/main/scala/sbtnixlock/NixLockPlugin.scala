package sbtnixlock

import sbt._
import sbt.Keys._
import java.security.MessageDigest
import java.nio.file.{Files, Path, Paths}
import scala.collection.mutable

object NixLockPlugin extends AutoPlugin {

  override def trigger = allRequirements

  object autoImport {
    val nixLock = taskKey[File]("Generate a Nix-consumable lockfile with dependency hashes")
    val nixLockFile = settingKey[File]("Path to the generated lockfile")
    val nixLockConfigurations = settingKey[Seq[Configuration]]("Configurations to include in the lockfile")
  }

  import autoImport._

  // Target directory types
  sealed trait TargetType
  case object Coursier extends TargetType
  case object Ivy extends TargetType
  case object SbtBoot extends TargetType

  // Artifact info with target and path
  case class ArtifactInfo(
    target: String,
    pathInTarget: String,
    sha256: String,
    url: String
  )

  // SBT configuration
  case class SbtConfig(
    sbtVersion: String,
    scalaVersion: String
  )

  override lazy val projectSettings: Seq[Setting[_]] = Seq(
    nixLockFile := baseDirectory.value / "nix-lock.json",

    nixLockConfigurations := Seq(Compile, Test, Runtime, Provided, Optional),

    nixLock := {
      val log = streams.value.log
      val lockfilePath = nixLockFile.value
      val configs = nixLockConfigurations.value
      val scalaVer = scalaVersion.value
      val sbtVer = sbtVersion.value
      val baseDir = baseDirectory.value

      log.info(s"Generating Nix lockfile at: ${lockfilePath.getAbsolutePath}")

      // Get the update report which contains all resolved dependencies
      val updateReport = update.value

      val allArtifacts = mutable.ListBuffer[ArtifactInfo]()

      // 1. Collect coursier/maven artifacts (project dependencies)
      log.info("Collecting project dependencies...")
      val coursierArtifacts = collectCoursierArtifacts(updateReport, configs, log)
      allArtifacts ++= coursierArtifacts

      // 2. Collect ivy cache artifacts (sbt plugins and their dependencies)
      log.info("Collecting ivy cache artifacts...")
      val ivyHome = sys.props.get("sbt.ivy.home")
        .map(Paths.get(_))
        .getOrElse(Paths.get(sys.props("user.home"), ".ivy2"))
      val ivyArtifacts = collectIvyArtifacts(ivyHome, log)
      allArtifacts ++= ivyArtifacts

      // 3. Collect sbt boot artifacts
      log.info("Collecting sbt boot artifacts...")
      val sbtBootDir = sys.props.get("sbt.boot.directory")
        .map(Paths.get(_))
        .getOrElse(Paths.get(sys.props("user.home"), ".sbt", "boot"))
      val bootArtifacts = collectSbtBootArtifacts(sbtBootDir, sbtVer, log)
      allArtifacts ++= bootArtifacts

      // Sort for reproducibility
      val sortedArtifacts = allArtifacts.toSeq.sortBy(a => (a.target, a.pathInTarget))

      // Generate JSON
      val sbtConfig = SbtConfig(sbtVer, scalaVer)
      val json = generateJson(sortedArtifacts, sbtConfig)
      IO.write(lockfilePath, json)

      log.info(s"Generated lockfile with ${sortedArtifacts.size} artifacts")
      log.info(s"  - Coursier: ${coursierArtifacts.size}")
      log.info(s"  - Ivy: ${ivyArtifacts.size}")
      log.info(s"  - Sbt-boot: ${bootArtifacts.size}")

      lockfilePath
    }
  )

  private def collectCoursierArtifacts(
    updateReport: UpdateReport,
    configs: Seq[Configuration],
    log: Logger
  ): Seq[ArtifactInfo] = {
    val artifacts = mutable.Map[String, ArtifactInfo]()

    for {
      configReport <- updateReport.configurations
      if configs.exists(_.name == configReport.configuration.name)
      moduleReport <- configReport.modules
      (artifact, file) <- moduleReport.artifacts
      if file.exists()
    } {
      val moduleId = moduleReport.module
      val key = s"${moduleId.organization}:${moduleId.name}:${moduleId.revision}:${artifact.classifier.getOrElse("")}:${artifact.`type`}"

      if (!artifacts.contains(key)) {
        val sha256 = calculateSha256(file)
        val url = constructMavenUrl(moduleId.organization, moduleId.name, moduleId.revision, artifact)

        // Construct coursier-style path
        val orgPath = moduleId.organization.replace('.', '/')
        val classifier = artifact.classifier.map(c => s"-$c").getOrElse("")
        val ext = artifact.extension
        val filename = s"${moduleId.name}-${moduleId.revision}$classifier.$ext"
        val pathInTarget = s"$orgPath/${moduleId.name}/${moduleId.revision}/$filename"

        val info = ArtifactInfo(
          target = "coursier",
          pathInTarget = pathInTarget,
          sha256 = sha256,
          url = url
        )

        artifacts(key) = info
        log.debug(s"Added coursier artifact: $pathInTarget")
      }
    }

    artifacts.values.toSeq
  }

  private def collectIvyArtifacts(ivyHome: Path, log: Logger): Seq[ArtifactInfo] = {
    val artifacts = mutable.ListBuffer[ArtifactInfo]()
    val cacheDir = ivyHome.resolve("cache")

    if (!Files.exists(cacheDir)) {
      log.warn(s"Ivy cache directory not found: $cacheDir")
      return Seq.empty
    }

    // Walk the ivy cache directory
    val jarFiles = Files.walk(cacheDir)
      .filter(p => Files.isRegularFile(p) && p.toString.endsWith(".jar"))
      .toArray
      .map(_.asInstanceOf[Path])

    for (jarPath <- jarFiles) {
      val relativePath = cacheDir.relativize(jarPath).toString
      val sha256 = calculateSha256(jarPath.toFile)

      // Try to construct URL from ivy path
      // Ivy cache structure: org.name/artifact-name/jars/artifact-name-version.jar
      val url = constructIvyUrl(relativePath)

      if (url.nonEmpty) {
        artifacts += ArtifactInfo(
          target = "ivy",
          pathInTarget = relativePath,
          sha256 = sha256,
          url = url
        )
        log.debug(s"Added ivy artifact: $relativePath")
      } else {
        log.debug(s"Skipping ivy artifact (couldn't determine URL): $relativePath")
      }
    }

    artifacts.toSeq
  }

  private def collectSbtBootArtifacts(bootDir: Path, sbtVersion: String, log: Logger): Seq[ArtifactInfo] = {
    val artifacts = mutable.ListBuffer[ArtifactInfo]()

    if (!Files.exists(bootDir)) {
      log.warn(s"Sbt boot directory not found: $bootDir")
      return Seq.empty
    }

    // Walk the boot directory for jar files
    val jarFiles = Files.walk(bootDir)
      .filter(p => Files.isRegularFile(p) && p.toString.endsWith(".jar"))
      .toArray
      .map(_.asInstanceOf[Path])

    for (jarPath <- jarFiles) {
      val relativePath = bootDir.relativize(jarPath).toString
      val sha256 = calculateSha256(jarPath.toFile)

      // Try to construct URL from boot path
      val url = constructBootUrl(relativePath)

      if (url.nonEmpty) {
        artifacts += ArtifactInfo(
          target = "sbt-boot",
          pathInTarget = relativePath,
          sha256 = sha256,
          url = url
        )
        log.debug(s"Added sbt-boot artifact: $relativePath")
      } else {
        log.debug(s"Skipping sbt-boot artifact (couldn't determine URL): $relativePath")
      }
    }

    artifacts.toSeq
  }

  private def constructIvyUrl(relativePath: String): String = {
    // Ivy cache path format: org.name/artifact-name/type/artifact-name-version.jar
    // Example: org.scala-sbt/sbt/jars/sbt-1.10.0.jar
    val parts = relativePath.split("/")
    if (parts.length >= 4) {
      val org = parts(0)
      val name = parts(1)
      val artifactType = parts(2)
      val filename = parts(3)

      // Extract version from filename
      // Format: name-version.jar or name-version-classifier.jar
      val versionPattern = s"$name-(.+)\\.jar".r
      filename match {
        case versionPattern(version) =>
          val orgPath = org.replace('.', '/')
          s"https://repo1.maven.org/maven2/$orgPath/$name/$version/$filename"
        case _ => ""
      }
    } else {
      ""
    }
  }

  private def constructBootUrl(relativePath: String): String = {
    // Boot path format varies, try to parse common patterns
    // Example: scala-2.12.20/lib/scala-library.jar
    // Example: scala-2.12.20/org.scala-sbt/sbt/1.10.0/jars/sbt.jar

    val parts = relativePath.split("/")

    // Look for Maven-style paths in boot directory
    // Pattern: scala-version/org/name/version/jars/filename.jar
    if (parts.length >= 5) {
      val orgIndex = parts.indexWhere(_.contains("."))
      if (orgIndex >= 0 && orgIndex + 3 < parts.length) {
        val org = parts(orgIndex)
        val name = parts(orgIndex + 1)
        val version = parts(orgIndex + 2)
        val filename = parts.last

        val orgPath = org.replace('.', '/')
        return s"https://repo1.maven.org/maven2/$orgPath/$name/$version/$filename"
      }
    }

    // For scala standard library in boot
    if (relativePath.contains("scala-library") || relativePath.contains("scala-compiler") || relativePath.contains("scala-reflect")) {
      val scalaVersionPattern = "scala-(\\d+\\.\\d+\\.\\d+)".r
      scalaVersionPattern.findFirstMatchIn(relativePath).map { m =>
        val scalaVersion = m.group(1)
        val filename = parts.last
        val artifactName = filename.replace(".jar", "")

        // Handle both 2.x and 3.x scala
        if (scalaVersion.startsWith("3.")) {
          s"https://repo1.maven.org/maven2/org/scala-lang/$artifactName/$scalaVersion/$filename"
        } else {
          s"https://repo1.maven.org/maven2/org/scala-lang/$artifactName/$scalaVersion/$filename"
        }
      }.getOrElse("")
    } else {
      ""
    }
  }

  private def calculateSha256(file: File): String = {
    val bytes = Files.readAllBytes(file.toPath)
    val digest = MessageDigest.getInstance("SHA-256")
    val hashBytes = digest.digest(bytes)
    hashBytes.map("%02x".format(_)).mkString
  }

  private def constructMavenUrl(
    org: String,
    name: String,
    version: String,
    artifact: Artifact
  ): String = {
    val orgPath = org.replace('.', '/')
    val classifier = artifact.classifier.map(c => s"-$c").getOrElse("")
    val ext = artifact.extension
    s"https://repo1.maven.org/maven2/$orgPath/$name/$version/$name-$version$classifier.$ext"
  }

  private def escapeJson(s: String): String = {
    s.replace("\\", "\\\\")
      .replace("\"", "\\\"")
      .replace("\n", "\\n")
      .replace("\r", "\\r")
      .replace("\t", "\\t")
  }

  private def generateJson(artifacts: Seq[ArtifactInfo], sbtConfig: SbtConfig): String = {
    val artifactsJson = artifacts.map { a =>
      s"""|    {
          |      "target": "${escapeJson(a.target)}",
          |      "pathInTarget": "${escapeJson(a.pathInTarget)}",
          |      "sha256": "${a.sha256}",
          |      "url": "${escapeJson(a.url)}"
          |    }""".stripMargin
    }.mkString(",\n")

    val timestamp = java.time.Instant.now().toString

    s"""|{
        |  "version": 2,
        |  "generated": "$timestamp",
        |  "sbtVersion": "${escapeJson(sbtConfig.sbtVersion)}",
        |  "scalaVersion": "${escapeJson(sbtConfig.scalaVersion)}",
        |  "artifacts": [
        |$artifactsJson
        |  ]
        |}
        |""".stripMargin
  }
}
