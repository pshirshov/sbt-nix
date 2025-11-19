ThisBuild / scalaVersion := "3.3.3"
ThisBuild / version := "0.1.0"
ThisBuild / organization := "example"

lazy val root = (project in file("."))
  .enablePlugins(JavaAppPackaging)
  .settings(
    name := "sbt-example",
    libraryDependencies ++= Seq(
      "com.lihaoyi" %% "os-lib" % "0.10.7",
      "com.lihaoyi" %% "upickle" % "3.3.1"
    ),
    assembly / mainClass := Some("example.Main"),
    assembly / assemblyJarName := "example.jar",
    // Native packager settings
    Compile / mainClass := Some("example.Main")
  )
