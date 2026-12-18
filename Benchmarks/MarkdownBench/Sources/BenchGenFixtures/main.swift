import BenchShared
import Foundation

let args = CommandLine.arguments
let outDir = args.count > 1 ? URL(fileURLWithPath: args[1]) : URL(fileURLWithPath: "fixtures")
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

for (name, bytes) in [("synthetic-10mb.md", 10 * 1024 * 1024), ("synthetic-100mb.md", 100 * 1024 * 1024)] {
    let url = outDir.appendingPathComponent(name)
    let data = BenchMarkdownDoc.generateDeterministicMarkdown(targetBytes: bytes)
    let hash = BenchMarkdownDoc.sha256Hex(data)
    try data.write(to: url)
    print("\(name): \(data.count) bytes  sha256=\(hash)")
}
