lazy val root = (project in file("."))
  .enablePlugins(SbtPlugin)
  .settings(
    name := "sbt-nix-lock",
    organization := "com.github.sbt-nix-lock",
    version := "0.1.0-SNAPSHOT",
    sbtPlugin := true,

    // Cross-build for sbt 1.x
    pluginCrossBuild / sbtVersion := "1.10.0",

    // Scala version for sbt 1.x
    scalaVersion := "2.12.20",

    // No external dependencies - using manual JSON serialization

    // Plugin description
    description := "SBT plugin to generate Nix-consumable dependency lockfiles with SHA256 hashes",
    licenses := Seq("MIT" -> url("https://opensource.org/licenses/MIT")),
    homepage := Some(url("https://github.com/sbt-nix-lock/sbt-nix-lock"))
  )
