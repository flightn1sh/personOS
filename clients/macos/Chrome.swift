import Foundation

func openChrome(_ tool: ToolLink?) -> String {
    guard let tool else { return "That tool isn't configured." }
    let state = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Application Support/Google/Chrome/Local State")
    guard let data = try? Data(contentsOf: state),
          let args = tool.arguments(localState: data) else {
        return "Check your Chrome profile and tool address."
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath:
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    process.arguments = args
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
        return "Opening it in Chrome."
    } catch {
        return "I couldn't launch Chrome."
    }
}
