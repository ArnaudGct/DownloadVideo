import Foundation

struct EngineEvent: Decodable {
  let id: String
  let stage: String
  let info: ProgressInfo?
}
private struct Reply<T: Decodable>: Decodable {
  var event: EngineEvent?
  var result: T?
  var error: Problem?
}

// The helper owns one process group per external command. Keep stdin open until
// completion; closing it also propagates cancellation when the application quits.
@MainActor
final class Engine {
  private var inputs = [String: FileHandle]()
  func cancel(_ id: String) { try? inputs.removeValue(forKey: id)?.close() }
  func stopAll() { for id in Array(inputs.keys) { cancel(id) } }
  func request<T: Decodable>(
    _ type: T.Type, _ fields: [String: Any], id: String = UUID().uuidString,
    progress: @escaping @MainActor (EngineEvent) -> Void = { _ in }
  ) async throws -> T {
    let input = Pipe()
    let output = Pipe()
    let process = Process()
    process.executableURL = Bundle.main.bundleURL.appendingPathComponent(
      "Contents/Helpers/downloadvideo-engine")
    process.environment = ProcessInfo.processInfo.environment.merging(
      ["DOWNLOADVIDEO_YOUTUBE_SESSIONS": YouTubeBrowser.root.path]) { _, new in new }
    process.standardInput = input
    process.standardOutput = output
    var data = try JSONSerialization.data(withJSONObject: fields)
    data.append(10)
    try process.run()
    let writer = input.fileHandleForWriting
    inputs[id] = writer
    defer { cancel(id) }
    try writer.write(contentsOf: data)
    return try await withCheckedThrowingContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        let stream = output.fileHandleForReading
        var buffer = Data()
        var result: T?
        var failure: Error?
        do {
          // A bounded Foundation read may wait for the full count or EOF on a pipe.
          while true {
            let chunk = stream.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 10) {
              let line = Data(buffer[..<newline])
              buffer.removeSubrange(...newline)
              let reply = try JSONDecoder().decode(Reply<T>.self, from: line)
              if let event = reply.event { DispatchQueue.main.async { progress(event) } }
              if let error = reply.error { failure = error }
              if let value = reply.result { result = value }
            }
          }
        } catch {
          failure = error
          try? writer.close()
        }
        process.waitUntilExit()
        if let failure {
          continuation.resume(throwing: failure)
        } else if process.terminationStatus == 0, let result {
          continuation.resume(returning: result)
        } else {
          continuation.resume(throwing: Problem(message: "Le moteur s’est interrompu."))
        }
      }
    }
  }
}
