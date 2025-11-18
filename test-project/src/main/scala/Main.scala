import cats.effect.IO
import cats.effect.unsafe.implicits.global
import io.circe.syntax._
import io.circe.generic.auto._

case class Message(text: String, count: Int)

object Main extends App {
  val message = Message("Hello from test-project!", 42)
  val json = message.asJson.spaces2

  val program: IO[Unit] = IO.println(s"JSON output:\n$json")

  program.unsafeRunSync()
}
