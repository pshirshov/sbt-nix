package sbtnixlock

import sbt._
import sbt.Keys._
import java.security.MessageDigest
import java.nio.file.Files

object NixLockPlugin extends AutoPlugin {

  override def trigger = allRequirements

  object autoImport {
    val nixLock = taskKey[File]("Generate a Nix-consumable lockfile with dependency hashes")
    val nixLockFile = settingKey[File]("Path to the generated lockfile")
    val nixLockConfigurations = settingKey[Seq[Configuration]]("Configurations to include in the lockfile")
  }

  import autoImport._

  // Case class for artifact info
  case class ArtifactInfo(
    org: String,
    name: String,
    version: String,
    classifier: Option[String],
    artifactType: String,
    sha256: String,
    url: String
  )

  override lazy val projectSettings: Seq[Setting[_]] = Seq(
    nixLockFile := baseDirectory.value / "nix-lock.json",

    nixLockConfigurations := Seq(Compile, Test, Runtime, Provided, Optional),

    nixLock := {
      val log = streams.value.log
      val lockfilePath = nixLockFile.value
      val configs = nixLockConfigurations.value

      log.info(s"Generating Nix lockfile at: ${lockfilePath.getAbsolutePath}")

      // Get the update report which contains all resolved dependencies
      val updateReport = update.value

      // Collect all unique artifacts across all configurations
      val allArtifacts = scala.collection.mutable.Map[String, ArtifactInfo]()

      for {
        configReport <- updateReport.configurations
        if configs.exists(_.name == configReport.configuration.name)
        moduleReport <- configReport.modules
        (artifact, file) <- moduleReport.artifacts
        if file.exists()
      } {
        val moduleId = moduleReport.module
        val key = s"${moduleId.organization}:${moduleId.name}:${moduleId.revision}:${artifact.classifier.getOrElse("")}:${artifact.`type`}"

        if (!allArtifacts.contains(key)) {
          val sha256 = calculateSha256(file)
          val url = constructMavenUrl(moduleId.organization, moduleId.name, moduleId.revision, artifact)

          val info = ArtifactInfo(
            org = moduleId.organization,
            name = moduleId.name,
            version = moduleId.revision,
            classifier = artifact.classifier,
            artifactType = artifact.`type`,
            sha256 = sha256,
            url = url
          )

          allArtifacts(key) = info
          log.debug(s"Added artifact: ${moduleId.organization}:${moduleId.name}:${moduleId.revision}")
        }
      }

      // Sort artifacts for reproducibility
      val sortedArtifacts = allArtifacts.values.toSeq.sortBy(a => (a.org, a.name, a.version))

      // Generate JSON manually
      val json = generateJson(sortedArtifacts)
      IO.write(lockfilePath, json)

      log.info(s"Generated lockfile with ${sortedArtifacts.size} artifacts")
      lockfilePath
    }
  )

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

  private def generateJson(artifacts: Seq[ArtifactInfo]): String = {
    val artifactsJson = artifacts.map { a =>
      val classifierJson = a.classifier match {
        case Some(c) => s""""${escapeJson(c)}""""
        case None => "null"
      }
      s"""|    {
          |      "org": "${escapeJson(a.org)}",
          |      "name": "${escapeJson(a.name)}",
          |      "version": "${escapeJson(a.version)}",
          |      "classifier": $classifierJson,
          |      "artifactType": "${escapeJson(a.artifactType)}",
          |      "sha256": "${a.sha256}",
          |      "url": "${escapeJson(a.url)}"
          |    }""".stripMargin
    }.mkString(",\n")

    val timestamp = java.time.Instant.now().toString

    s"""|{
        |  "version": 1,
        |  "generated": "$timestamp",
        |  "artifacts": [
        |$artifactsJson
        |  ]
        |}
        |""".stripMargin
  }
}
