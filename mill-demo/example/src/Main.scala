package example

import upickle.default._

case class Person(name: String, age: Int) derives ReadWriter

@main def run(): Unit = {
  val person = Person("Alice", 30)
  val json = write(person)
  println(s"JSON: $json")

  val parsed = read[Person](json)
  println(s"Parsed: $parsed")

  val cwd = os.pwd
  println(s"Current directory: $cwd")
}
