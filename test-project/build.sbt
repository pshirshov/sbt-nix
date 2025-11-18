lazy val root = (project in file("."))
  .settings(
    name := "test-project",
    version := "0.1.0",
    scalaVersion := "3.3.4",

    // Sample dependencies to test lockfile generation
    libraryDependencies ++= Seq(
      // Typelevel ecosystem
      "org.typelevel" %% "cats-core" % "2.12.0",
      "org.typelevel" %% "cats-effect" % "3.5.7",

      // JSON
      "io.circe" %% "circe-core" % "0.14.10",
      "io.circe" %% "circe-generic" % "0.14.10",
      "io.circe" %% "circe-parser" % "0.14.10",

      // HTTP
      "org.http4s" %% "http4s-core" % "0.23.30",

      // Testing
      "org.scalatest" %% "scalatest" % "3.2.19" % Test
    )
  )
