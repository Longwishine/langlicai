import Foundation
import AppKit
import Darwin
import UpdateCore

func run(_ executable: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw UpdateFailure.installFailed }
}

func install() throws {
    let args = CommandLine.arguments
    #if DEBUG
    let testInstall = args.count == 5 && args[4] == "--test-install"
    #else
    let testInstall = false
    #endif
    guard (args.count == 4 || testInstall), let pid = Int32(args[2]), pid > 1 else { throw UpdateFailure.installFailed }
    let work = URL(fileURLWithPath: args[1], isDirectory: true)
    let target = URL(fileURLWithPath: args[3], isDirectory: true)
    if testInstall {
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/"
        guard target.resolvingSymlinksInPath().path.hasPrefix(temporary),
              work.resolvingSymlinksInPath().path.hasPrefix(temporary) else { throw UpdateFailure.installFailed }
    }
    let fm = FileManager.default
    let manifest = try Data(contentsOf: work.appendingPathComponent("manifest.json"))
    let signature = try Data(contentsOf: work.appendingPathComponent("manifest.sig"))
    let release = try UpdateRelease.verify(manifest: manifest, signature: signature)
    let archive = work.appendingPathComponent(release.archiveName)
    try release.verifyArchive(at: archive)
    guard target.pathExtension == "app",
          let old = Bundle(url: target), old.bundleIdentifier == "com.longwishine.MacPortfolioDashboard",
          let oldBuild = Int(old.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""),
          release.build > oldBuild else { throw UpdateFailure.invalidBundle }

    let stage = target.deletingLastPathComponent().appendingPathComponent(".langlicai-update-" + UUID().uuidString)
    try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: stage) }
    try run("/usr/bin/ditto", ["-x", "-k", archive.path, stage.path])
    let candidate = stage.appendingPathComponent("浪理财.app")
    guard let bundle = Bundle(url: candidate), bundle.bundleIdentifier == old.bundleIdentifier,
          bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == release.version,
          bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == String(release.build),
          fm.isExecutableFile(atPath: candidate.appendingPathComponent("Contents/MacOS/MacPortfolioDashboard").path)
    else { throw UpdateFailure.invalidBundle }
    try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", candidate.path])

    let deadline = Date().addingTimeInterval(90)
    while kill(pid, 0) == 0 || errno == EPERM {
        guard Date() < deadline else { throw UpdateFailure.installFailed }
        Thread.sleep(forTimeInterval: 0.25)
    }
    let backup = target.deletingLastPathComponent().appendingPathComponent(".langlicai-backup-" + UUID().uuidString + ".app")
    try fm.moveItem(at: target, to: backup)
    do {
        try fm.moveItem(at: candidate, to: target)
    } catch {
        try? fm.moveItem(at: backup, to: target)
        throw error
    }
    if !testInstall {
        do {
            try run("/usr/bin/open", ["-n", target.path])
        } catch {
            try? fm.moveItem(at: target, to: candidate)
            try? fm.moveItem(at: backup, to: target)
            try? run("/usr/bin/open", ["-n", target.path])
            throw error
        }
    }
    // Retain the previous bundle for manual recovery if the new app fails to launch.
    print("Updated. Previous app: \(backup.path)")
    try? fm.removeItem(at: work)
}

do {
    try install()
} catch {
    let message = "Update failed: \(error.localizedDescription)\n"
    FileHandle.standardError.write(Data(message.utf8))
    if CommandLine.arguments.count == 4 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "浪理财更新失败"
        alert.informativeText = error.localizedDescription + "\n原应用已保留。"
        alert.addButton(withTitle: "好")
        alert.runModal()
        let reopen = Process()
        reopen.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        reopen.arguments = ["-n", CommandLine.arguments[3]]
        try? reopen.run()
    }
    exit(1)
}
