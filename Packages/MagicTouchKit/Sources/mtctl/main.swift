import Foundation
import MTCtlCore

// mtctl: validate, simulate, replay, run actions, listen, diagnose, watch events, dump frames
// (docs/13). The commands live in MTCtlCore so tests can reach them.
exit(await MTCtl.run(Array(CommandLine.arguments.dropFirst())))
