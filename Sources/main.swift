import Foundation

if CommandLine.arguments.contains("--selftest") {
    SelfTest.run(arguments: CommandLine.arguments)
}

TakeItApplication.run()
