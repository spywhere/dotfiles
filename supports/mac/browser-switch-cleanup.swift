#!/usr/bin/env swift

import AppKit
import Foundation

let bundleIdentifier = "com.nsrover.toggleDefaultBrowser"
let hiddenPathsKey = "HiddenBrowserPaths"
let arguments = Set(CommandLine.arguments.dropFirst())
let dryRun = arguments.contains("--dry-run")

if arguments.contains("--help") {
    print("Usage: browser-switch-cleanup [--dry-run]")
    print("")
    print("Keeps web browsers installed in /Applications, ~/Applications, or /System")
    print("and hides development, archive, and cache builds from BrowserSwitch.")
    exit(EXIT_SUCCESS)
}

let unknownArguments = arguments.subtracting(["--dry-run"])
if !unknownArguments.isEmpty {
    fputs("Unknown argument: \(unknownArguments.sorted().joined(separator: ", "))\n", stderr)
    exit(EXIT_FAILURE)
}

func run(_ executable: String, _ arguments: [String]) throws -> (status: Int32, output: Data, error: Data) {
    let process = Process()
    let output = Pipe()
    let error = Pipe()

    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardOutput = output
    process.standardError = error

    try process.run()
    process.waitUntilExit()

    return (
        process.terminationStatus,
        output.fileHandleForReading.readDataToEndOfFile(),
        error.fileHandleForReading.readDataToEndOfFile()
    )
}

func existingHiddenPaths() -> Set<String> {
    guard let result = try? run("/usr/bin/defaults", ["export", bundleIdentifier, "-"]),
          result.status == 0,
          let plist = try? PropertyListSerialization.propertyList(from: result.output, options: [], format: nil),
          let dictionary = plist as? [String: Any],
          let paths = dictionary[hiddenPathsKey] as? [String] else {
        return []
    }

    return Set(paths)
}

func isInstalledApplication(_ path: String) -> Bool {
    let homeApplications = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Applications", isDirectory: true).path + "/"

    if path.hasPrefix("/Applications/")
        || path.hasPrefix(homeApplications)
        || path.hasPrefix("/System/") {
        return true
    }

    let components = URL(fileURLWithPath: path).pathComponents
    guard components.count > 4, components[1] == "Volumes" else {
        return false
    }

    let volumeRelativePath = "/" + components.dropFirst(3).joined(separator: "/")
    return volumeRelativePath.hasPrefix("/Applications/")
        || volumeRelativePath.hasPrefix(homeApplications)
        || volumeRelativePath.hasPrefix("/System/")
}

var browserURLs = Set<URL>()
for scheme in ["http", "https"] {
    guard let url = URL(string: scheme + "://www.apple.com") else {
        continue
    }
    browserURLs.formUnion(NSWorkspace.shared.urlsForApplications(toOpen: url))
}

// LaunchServices can forget and later rediscover build products through Spotlight.
// Include every indexed app that declares itself as an HTTP handler so one cleanup
// remains effective after those registrations return.
if let result = try? run(
    "/usr/bin/mdfind",
    ["kMDItemContentType == \"com.apple.application-bundle\""]
) {
    if result.status == 0, let output = String(data: result.output, encoding: .utf8) {
        for path in output.split(separator: "\n").map(String.init) {
            let appURL = URL(fileURLWithPath: path)
            guard let info = Bundle(url: appURL)?.infoDictionary,
                  let urlTypes = info["CFBundleURLTypes"] as? [[String: Any]] else {
                continue
            }

            let schemes = urlTypes
                .compactMap { $0["CFBundleURLSchemes"] as? [String] }
                .flatMap { $0 }
                .map { $0.lowercased() }

            if schemes.contains("http") || schemes.contains("https") {
                browserURLs.insert(appURL)
            }
        }
    }
}

let discoveredHiddenPaths = Set(browserURLs.map { $0.standardizedFileURL.path })
    .filter { !isInstalledApplication($0) }
let hiddenPaths = existingHiddenPaths().union(discoveredHiddenPaths).sorted()

if discoveredHiddenPaths.isEmpty {
    print("BrowserSwitch is already clean; no non-installed browser builds were found.")
    exit(EXIT_SUCCESS)
}

print("BrowserSwitch will hide \(discoveredHiddenPaths.count) non-installed browser build(s):")
for path in discoveredHiddenPaths.sorted() {
    print("  " + path)
}

if dryRun {
    exit(EXIT_SUCCESS)
}

let runningApplications = NSRunningApplication.runningApplications(
    withBundleIdentifier: bundleIdentifier
)
for application in runningApplications {
    _ = application.terminate()
}

let deadline = Date().addingTimeInterval(3)
while Date() < deadline && runningApplications.contains(where: { !$0.isTerminated }) {
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}

var defaultsArguments = ["write", bundleIdentifier, hiddenPathsKey, "-array"]
defaultsArguments.append(contentsOf: hiddenPaths)

let result: (status: Int32, output: Data, error: Data)
do {
    result = try run("/usr/bin/defaults", defaultsArguments)
} catch {
    fputs("Could not run defaults: \(error.localizedDescription)\n", stderr)
    exit(EXIT_FAILURE)
}

if result.status != 0 {
    let message = String(data: result.error, encoding: .utf8) ?? "Unknown defaults error"
    fputs(message, stderr)
    fputs("\nBrowserSwitch stores preferences in a protected app container.\n", stderr)
    fputs("Grant your terminal Full Disk Access, then run this script again.\n", stderr)
    exit(EXIT_FAILURE)
}

if !runningApplications.isEmpty {
    NSWorkspace.shared.openApplication(
        at: URL(fileURLWithPath: "/Applications/BrowserSwitch.app"),
        configuration: NSWorkspace.OpenConfiguration()
    ) { _, error in
        if let error = error {
            fputs("BrowserSwitch was cleaned, but could not be reopened: \(error.localizedDescription)\n", stderr)
        }
        CFRunLoopStop(CFRunLoopGetCurrent())
    }
    CFRunLoopRun()
}

print("BrowserSwitch browser list cleaned.")
