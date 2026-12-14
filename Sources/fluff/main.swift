import Foundation
import FluffKit

// Everything lives in FluffKit/CLI, where it is tested. This file only connects it to the process.
// Before any store opens its file: bring over what the app kept under its old name.
LegacyData.carryOver()
let code = await CLI.run(
    arguments: Array(CommandLine.arguments.dropFirst()),
    environment: .live(),
    output: .standard
)
exit(code)
