import Foundation
import Darwin

public enum TerraformImporter {
    /// Synchronous, reentrant and cancellation-aware. Call from a background task.
    public static func load(_ selection: URL) throws -> TerraformImportResult {
        try Task.checkCancellation()
        let loader = Loader()
        try loader.load(selection)
        return try Resolution(scopes: loader.scopes, diagnostics: loader.diagnostics).run(fileCount: loader.fileCount)
    }
}

private final class Loader {
    var scopes = [String: ModuleScope]()
    var diagnostics = [TerraformDiagnostic]()
    private var cache = [String: [Block]]()
    var fileCount: Int { cache.count }
    private var selectedFile: URL?
    private var root: URL!
    private let fm = FileManager.default
    private let ignored = [".terraform", ".git", ".hg", ".svn"]
    private var bytesRead = 0

    func load(_ selection: URL) throws {
        let url = selection.standardizedFileURL
        let loc = TerraformLocation(file: url.lastPathComponent, line: 1, column: 1)
        guard selection.isFileURL, !url.pathComponents.contains(where: ignored.contains),
              let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              info.isSymbolicLink != true else {
            issue(.unreadableFile, loc); return
        }
        let directory = info.isDirectory == true
        guard directory || url.pathExtension == "tf" else { issue(.unreadableFile, loc); return }
        if !directory { selectedFile = url }
        root = (directory ? url : url.deletingLastPathComponent()).resolvingSymlinksInPath()
        try visit(directory: root, only: directory ? nil : url.lastPathComponent, path: "", parent: nil,
                  call: nil, ancestors: [], at: loc)
    }

    private func issue(_ code: TerraformDiagnostic.Code, _ loc: TerraformLocation) {
        diagnostics.append(.init(severity: .error, code: code, location: loc))
    }

    private func visit(directory: URL, only: String?, path: String, parent: String?, call: Block?,
                       ancestors: Set<String>, at location: TerraformLocation) throws {
        try Task.checkCancellation()
        guard !ancestors.contains(directory.path) else { issue(.recursiveModule, location); return }
        guard ancestors.count < 48, scopes.count < 2048 else { issue(.expansionLimit, location); return }
        let files: [String]
        if let only { files = [only] }
        else {
            do { files = try fm.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".tf") && !$0.hasPrefix(".") }.sorted() }
            catch { issue(.unavailableModule, location); return }
        }
        var blocks = [Block]()
        for file in files {
            try Task.checkCancellation()
            let url = directory.appendingPathComponent(file)
            let relative = url.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
            if let parsed = cache[relative] { blocks += parsed; continue }
            let loc = TerraformLocation(file: relative, line: 1, column: 1)
            do {
                let data = try read(relative)
                var parser = HCLReader(data: data, file: relative)
                let parsed = try parser.parse()
                cache[relative] = parsed
                blocks += parsed
                diagnostics += parser.diagnostics
            } catch is CancellationError { throw CancellationError() }
            catch { issue(.unreadableFile, loc) }
        }
        var scope = ModuleScope(path: path, parent: parent, call: call, blocks: blocks)
        for block in blocks {
            let key: String
            let binding: Attribute?
            switch block.kind {
            case "locals":
                for attr in block.attributes {
                    if scope.bindings.updateValue(attr, forKey: "local." + attr.name) != nil { issue(.duplicate, attr.location) }
                }
                continue
            case "variable", "output":
                guard block.labels.count == 1 else { issue(.syntax, block.location); continue }
                if block.kind == "variable", !scope.variables.insert(block.labels[0]).inserted {
                    issue(.duplicate, block.location)
                    continue
                }
                key = (block.kind == "variable" ? "var." : "output.") + block.labels[0]
                binding = block.attribute(block.kind == "variable" ? "default" : "value")
                if let marked = block.attribute("sensitive") {
                    switch marked.expression {
                    case .literal(.bool(false)): break
                    case .literal(.bool(true)): scope.sensitive.insert(key)
                    default:
                        scope.sensitive.insert(key)
                        issue(.invalidAttribute, marked.location)
                    }
                }
            default: continue
            }
            if let binding, scope.bindings.updateValue(binding, forKey: key) != nil { issue(.duplicate, block.location) }
        }
        scopes[path] = scope
        for block in blocks where block.kind == "module" {
            guard block.labels.count == 1, let source = block.attribute("source"),
                  case .literal(.string(let relative)) = source.expression else { issue(.unavailableModule, block.location); continue }
            guard relative.hasPrefix("./") || relative.hasPrefix("../") else { issue(.externalModule, source.location); continue }
            let child = directory.appendingPathComponent(relative).standardizedFileURL
            guard !relative.utf8.contains(0), !relative.split(separator: "/").contains(where: { ignored.contains(String($0)) }),
                  child.pathComponents.starts(with: root.pathComponents),
                  child.resolvingSymlinksInPath().path == child.path else { issue(.unavailableModule, source.location); continue }
            let childPath = qualify(path, "module." + block.labels[0])
            guard scopes[childPath] == nil else { issue(.duplicate, block.location); continue }
            guard block.attribute("count") == nil && block.attribute("for_each") == nil else { issue(.unsupportedExpression, block.location); continue }
            try visit(directory: child, only: nil, path: childPath, parent: path, call: block,
                      ancestors: ancestors.union([directory.path]), at: source.location)
            if scopes[childPath] != nil { scopes[path]?.children[block.labels[0]] = childPath }
        }
    }

    // Walk from the selected root with no-follow descriptors, including the final file.
    private func read(_ relative: String) throws -> Data {
        // A sandbox extension for a single file need not allow opening its parent.
        let direct = selectedFile?.lastPathComponent == relative ? selectedFile : nil
        var fd = direct.map { open($0.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW) }
            ?? open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(fd) }
        let parts = direct == nil ? relative.split(separator: "/") : []
        for (index, part) in parts.enumerated() {
            let flags = O_RDONLY | O_NOFOLLOW | O_NONBLOCK | (index + 1 < parts.count ? O_DIRECTORY : 0)
            let next = openat(fd, String(part), flags)
            guard next >= 0 else { throw CocoaError(.fileReadNoPermission) }
            close(fd)
            fd = next
        }
        var stat = Darwin.stat()
        guard fstat(fd, &stat) == 0, stat.st_mode & S_IFMT == S_IFREG,
              stat.st_size <= 8_388_608, bytesRead + Int(stat.st_size) <= 128_000_000 else { throw CocoaError(.fileReadUnknown) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let data = try handle.read(upToCount: Int(stat.st_size) + 1) ?? Data()
        guard data.count == stat.st_size else { throw CocoaError(.fileReadUnknown) }
        bytesRead += data.count
        return data
    }
}
