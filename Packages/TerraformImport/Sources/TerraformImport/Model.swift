import Foundation

public struct TerraformLocation: Hashable, Sendable {
    public let file: String
    public let line: Int
    /// One-based UTF-8 byte column, as reported by Tree-sitter.
    public let column: Int
}

public struct TerraformDiagnostic: Hashable, Sendable {
    public enum Severity: Sendable { case warning, error }
    public enum Code: String, Sendable {
        case syntax, unsupportedExpression, unsupportedBlock, invalidAttribute, duplicate
        case unresolvedReference, unresolvedConditional, circularDependency, recursiveModule, unavailableModule
        case externalModule, unreadableFile, unresolvedExpansion, expansionLimit, evaluationLimit
    }
    public let severity: Severity
    public let code: Code
    public let location: TerraformLocation
}

public indirect enum TerraformValue: Equatable, Sendable {
    case string(String), number(Double), bool(Bool), null
    case stringSet(Set<String>), list([Self]), object([String: Self]), unknown, sensitive
}

/// Literal-free expression syntax for inspecting symbolic/unsupported computations.
/// Named nodes use the HCL grammar names. Operators retain their spelling.
public struct TerraformExpression: Equatable, Sendable {
    public let kind: String
    public let identifier: String?
    public let children: [Self]
}

public struct TerraformAttribute: Equatable, Sendable {
    public let value: TerraformValue
    public let location: TerraformLocation
    public let expression: TerraformExpression
    /// Symbolic traversals, including those inside unsupported operations.
    public let references: [String]
    /// Includes string-set each.value and values selected through an instance key.
    /// Retain the evaluated value for resolution, but exclude it from free-form display.
    public let usesInstanceKey: Bool
}

public struct TerraformBlock: Equatable, Sendable {
    public let kind: String
    public let labels: [String]
    public let location: TerraformLocation
    public let attributes: [String: TerraformAttribute]
    public let blocks: [Self]
}

public struct TerraformResource: Equatable, Sendable {
    public enum Mode: Sendable { case managed, data }
    public let address: String
    public let modulePath: String
    public let type: String
    public let name: String
    public let mode: Mode
    public let provider: String
    public let providerAlias: String?
    public let block: TerraformBlock
    public let expansionUnresolved: Bool
    public let hasUnresolvedReferences: Bool

    public enum Status: Sendable { case resolved, symbolic, unresolved }
    public var status: Status {
        if expansionUnresolved || hasUnresolvedReferences { return .unresolved }
        return block.containsSymbolicValues ? .symbolic : .resolved
    }

    /// Explicit display allowlist. Instance keys, configuration values and paths stay private.
    public var displayMetadata: [String: String] {
        ["type": type, "name": name, "mode": mode == .managed ? "resource" : "data"]
    }
}

public struct TerraformDependency: Hashable, Sendable {
    public enum Kind: String, Sendable {
        case explicit, attribute, moduleInput, moduleOutput, dataSource, unresolved
    }
    public let source: String
    public let target: String
    public let kind: Kind
    public let attribute: String
    /// The consuming expression includes a choice whose branch could not be determined.
    public let hasUnresolvedConditional: Bool
    public let location: TerraformLocation
}

public struct TerraformModule: Equatable, Sendable {
    public let path: String
    /// Configuration declarations, including provider, terraform, output and module blocks.
    public let unresolvedModuleCalls: [String]
    public let declarations: [TerraformBlock]
}

public struct TerraformImportResult: Sendable {
    /// Distinct successfully parsed input files, including empty files and local modules.
    public let fileCount: Int
    public let modules: [TerraformModule]
    public let graph: TerraformDependencyGraph
    public let diagnostics: [TerraformDiagnostic]
}

private extension TerraformBlock {
    var containsSymbolicValues: Bool {
        attributes.values.contains { $0.value.containsUnknown } || blocks.contains { $0.containsSymbolicValues }
    }
}

private extension TerraformValue {
    var containsUnknown: Bool {
        switch self {
        case .unknown: true
        case .list(let values): values.contains { $0.containsUnknown }
        case .object(let values): values.values.contains { $0.containsUnknown }
        default: false
        }
    }
}
