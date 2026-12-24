# Terraform configuration import

Phase 1 lives in `Packages/TerraformImport`. The app and its SwiftPM test target link the same library. Its synchronous entry point is reentrant, and its results are Swift value types conforming to `Sendable`.

```swift
import Foundation
import TerraformImport

func inspectProject(at selectedURL: URL) async throws -> [String] {
    let worker = Task.detached(priority: .utility) {
        try TerraformImporter.load(selectedURL)
    }
    let result = try await withTaskCancellationHandler {
        try await worker.value
    } onCancel: {
        worker.cancel()
    }
    return result.graph.resources.compactMap { $0.displayMetadata["name"] }
}
```

## Import pipeline

1. The loader reads a selected file or the immediate visible `.tf` files in a selected directory, in filename order. Only literal relative module calls trigger further directory visits. Each source file is parsed once per import and can be instantiated under multiple module paths. The boundary is the selected directory or the selected file's parent. The caller must hold any necessary macOS security-scoped access for the duration of the call.
2. Tree-sitter builds a concrete HCL syntax tree. The Swift reader converts declarations, nested blocks and expressions into transient structures with project-relative filenames and one-based line and UTF-8 byte column numbers. Parse errors yield diagnostics and recoverable blocks. Raw buffers and Tree-sitter trees are released after each file.
3. The evaluator resolves declarations in module scope, binds inputs in their caller's scope and follows outputs back into the callee. The resolver indexes all resource instances before linking references, so declaration order is immaterial. No Terraform executable, provider, remote service, environment lookup or configuration-defined program participates.
4. The result contains module declarations, resource records, a dependency graph and diagnostics. Source syntax and static attribute values are available in memory for inspection. A literal-free expression tree preserves operators, function names and traversals even when evaluation yields `.unknown`. Diagnostics contain a severity, code and location.

The pinned C runtime and HCL grammar build from source with SwiftPM for both Mac architectures. Their licenses ship in the package resource bundle. SwiftHCL v0.1.0 requires macOS 15, above the app's macOS 14 minimum. HashiCorp's reference implementation uses Go. [Tree-sitter runtime](https://github.com/tree-sitter/tree-sitter/tree/v0.25.10) · [HCL grammar](https://github.com/tree-sitter-grammars/tree-sitter-hcl/tree/v1.2.0) · [SwiftHCL manifest](https://github.com/jen20/swift-hcl/blob/v0.1.0/Package.swift) · [HashiCorp HCL](https://github.com/hashicorp/hcl)

## Graph and Phase 2 consumption

Use `graph.resources` for all instances and `graph.resource(at:)` for indexed address lookup. Addresses include the module path, data-source prefix and any count index or quoted for_each key. Use them as internal synchronization keys. Group resources by `modulePath`. Each resource carries its type, logical name, provider selection, classification, evaluated attributes, nested blocks, source locations and resolution status.

An edge points **from the consumer to its prerequisite**. For example, a subnet with `vpc_id = aws_vpc.main.id` has an outgoing dependency on the VPC. `dependencies(of:)` returns outgoing edges and `dependents(of:)` returns incoming edges. Edges retain the consumer's attribute path and source location. The kinds distinguish explicit ordering, ordinary attribute references, data-source references, module inputs, module outputs and unresolved targets. Module membership expresses containment. Network topology and traffic direction require separate domain evidence.

A known Boolean condition selects one branch. For an unknown or sensitive condition the evaluator retains possible references and propagates uncertainty through locals, collections and local module inputs and outputs. The resolver marks dependencies from the affected attribute with `hasUnresolvedConditional` and emits an `unresolvedConditional` warning at the consuming attribute. Dependency View retains those references for inspection. The warning contains no expression text or branch values.

`roots` contains resources with no outgoing dependencies. `cycles()` returns strongly connected components including self-loops. `dependencyOrder()` returns a deterministic prerequisite-first order for the portion that can be ordered. Iterate the full resource list when displaying partial results. Check `graph.unresolved`, module `unresolvedModuleCalls` and diagnostics for missing information.

**Display boundary.** Use `resource.displayMetadata` for diagram labels. Its allowlist contains only the resource type, logical name and mode. Addresses can contain user-defined instance keys. Treat addresses, paths, attribute values, module declarations and expression identifiers as private configuration data. Keep those fields out of labels, telemetry, logs and serialized diagrams by default. Declared sensitive defaults, values and derived expressions are redacted. Ordinary unmarked literals remain available to the engine. The parser cannot identify every unmarked credential.

## Static subset and limits

- Parses resources, data sources, providers, terraform settings, variables, locals, outputs, module calls, nested blocks, comments, quoted templates and heredocs. Provider resource types are open-ended.
- Evaluates literal strings, booleans, finite numbers, nulls, tuples, static-key objects, variable defaults, locals, simple interpolations, constant selections, boolean conditionals and string-list `toset`. Numbers use Swift `Double`. Required inputs without defaults remain unknown. Runtime resource attributes remain symbolic even when their resource dependency resolves.
- Expands known count and map or string-set for_each values. Resolves `count.index`, `each.key` and `each.value` in instances. Zero instances produce no resource nodes. Unknown, invalid or oversized repetition leaves a logical record with `expansionUnresolved`. Splats and unknown indices conservatively reference the resource family. Known indices select one instance.
- Other function calls, arithmetic, comprehensions, directives and provider behavior remain symbolic. Dependencies in unsupported expressions are best effort. Template interpolation supports scalar substitutions and common quoted-string escapes. Schema validation, override-file merge semantics, dynamic-block expansion, repeated module calls, Terraform JSON, state and variable override files are outside this subset. Module outputs and inputs resolve within ordinary local module calls. Remote calls remain declarations with diagnostics.
- The loader rejects symlinked inputs and follows only local modules inside the project. File reads use directory-relative no-follow descriptors and verify regular files. Source limits are 8 MiB per file and 128 MB per import. Module traversal is capped at 48 levels and 2,048 calls. Evaluation has depth and work limits, interpolated strings are capped at 1 MiB, and expansion is capped at 1,024 instances per declaration. A cumulative expansion budget of 100,000 resources collapses subsequent multi-instance declarations. Graph fan-out has a one-million-edge budget. Limits yield partial results and diagnostics. Cancellation throws `CancellationError`.

## Fixtures and verification

Run `swift test` from the repository root. The XCTest fixtures include a single file, a multi-file network, repeated calls to a local module, malformed and sensitive inputs, and a two-zone three-tier AWS example. `Tests/InfraCanvasTests/Fixtures/ThreeTier` produces 23 resource instances for Phase 2 demonstrations. It describes a public load balancer, private application instances and a managed database. The application AMI is a required input.

## Phase 2 — native diagram generation

The app target owns the conversion in `Sources/InfraCanvas/Models`. The synchronous, throwing `TerraformDiagramBuilder.build(_:options:mappers:)` takes a Phase 1 result and performs no file access. It returns a detached `TerraformDiagramResult` containing a standard `Board`, address-to-node UUIDs, immediate parent addresses and three address sets. `filtered` records exclusions, `collapsed` records supporting resources represented indirectly, and `unmapped` records types without a mapping, including any filtered ones. Unmapped visible records use the editable Component template. Retain Phase 1 diagnostics and `graph.unresolved` separately for review.

### Phase 3 integration

**File → Import → Terraform Configuration…** invokes `TerraformPresenter` in `Views/TerraformImportSheet.swift`. The native open panel accepts a folder or one file. The presenter retains one import session. It uses a sheet when there is a document window and a standalone panel otherwise. Choosing another source preserves options. Cancelling releases the session and never applies an intermediate result.

- `TerraformAnalysis.load` holds security-scoped access only around local analysis. Single-file access uses the selected file descriptor without requiring directory access. The loader reports distinct parsed file count from its cache, including empty files. The module count includes the root. References count resolved graph edges before filtering.
- `TerraformSession` runs analysis and generation in cancellable detached tasks. A 200 ms debounce coalesces option changes. Each change clears the previous result and disables Import. Cancellation checks precede publication on the main actor. Only the parsed result is reused. No source data or import preferences are persisted.
- `TerraformPreview` reports visible components separately from zones, filtered resources, collapsed resources, generic types and rendered edges. The optional thumbnail uses BoardRouteCache and BoardRenderer for up to 80 nodes and 100 edges. Dependency references use straight dashed arrows to avoid costly routing to enclosing zones.
- Notices use fixed messages, validated basenames and line numbers. Required root variables without defaults produce warnings. The panel lists up to 50 diagnostics. Partial imports require a nonempty board with valid geometry and connector identities.
- `TerraformTarget` weakly captures the original store and checks its document session and page UUID before applying. New documents use a transient UUID to transfer a prepared, dirty BoardStore into a new WindowGroup scene. Existing board and page imports use native paste with remapped IDs. They share a single named undo snapshot with selection and viewport restoration. Board insertion fits only the imported selection.

The following example shows the engine path for an existing board when a caller already holds file access. Use the presenter for the complete interactive workflow.

```swift
import Foundation
import TerraformImport

@MainActor
func importProject(from url: URL, into store: BoardStore, newPage: Bool) async throws {
    let worker = Task.detached(priority: .userInitiated) {
        let input = try TerraformImporter.load(url)
        return try TerraformDiagramBuilder.build(input, options: .init(mode: .architecture))
    }
    let diagram = try await withTaskCancellationHandler {
        try await worker.value
    } onCancel: {
        worker.cancel()
    }
    try Task.checkCancellation()
    store.insertTerraformDiagram(diagram, intoNewPage: newPage)
}
```

The result's UUIDs describe the generated board before paste. Empty results leave the destination unchanged. The existing board schema is unchanged.

| TerraformDiagramOptions property | Default and effect |
| --- | --- |
| mode | `.architecture` interprets service relationships. `.dependency` shows resolved references and explicit ordering. |
| includeIAM, includeDataSources, includeSecurityGroups | Each defaults to false in both modes. |
| includeSupportingResources | `nil` hides supporting nodes in architecture and shows them in dependency mode. A Boolean overrides this. |
| groupByVPC, groupBySubnet | Both true. Disabling a boundary retains its resource as a card. |
| automaticallyArrange | True. False uses compact address-ordered placement within each boundary. |
| showAssociations | True. Controls neutral association and security links in Architecture View. Forwarding and dependency arrows are unaffected. |
| includeSubtitles | True. False preserves Shape Data. |

### Mapping and display

`TerraformResourceMapper` returns a catalog template, description, layout tier and supporting flag. The first matching mapper wins. Supply additional mappers in the builder's array for future providers. AWS-specific graph interpretation lives in `TerraformRelationships`.

The 49 AWS mappings below omit the common `aws_` prefix.

| Representation | Resource suffixes |
| --- | --- |
| Nested zones | vpc, subnet |
| Network gateways, routing, security, addressing and peering | internet_gateway, nat_gateway, route_table, default_route_table, security_group, network_acl, vpc_peering_connection, eip, vpn_gateway, vpc_endpoint |
| Compute, scaling, functions and containers | instance, launch_template, autoscaling_group, lambda_function, ecs_cluster, ecs_service, eks_cluster, eks_node_group |
| Load balancing | lb, alb, lb_target_group |
| Object, file and block storage | s3_bucket, efs_file_system, ebs_volume |
| Database cylinders and cache cards | db_instance, rds_cluster, dynamodb_table, elasticache_cluster, elasticache_replication_group |
| DNS, CDN, queues, notifications and APIs | route53_record, cloudfront_distribution, sqs_queue, sns_topic, api_gateway_rest_api, apigatewayv2_api |
| Identity, monitoring and secrets | iam_role, iam_policy, cloudwatch_log_group, secretsmanager_secret, kms_key |
| Supporting associations, routes and listeners | route_table_association, main_route_table_association, route, lb_listener, lb_target_group_attachment, db_subnet_group, elasticache_subnet_group |

`TerraformDisplay` starts from Phase 1 displayMetadata and accepts a narrow selection of evaluated values for Phase 2. Titles prefer a validated Name tag, configured name or identifier, then a humanized logical name or type. AppKit font measurements and renderer text rectangles determine widths. Shape Data includes public configuration identifiers, provider, module, source basename and line, and available network and instance details. Plain and count addresses are stable identifiers. Quoted instance addresses use SHA-256 of the complete UTF-8 address so saved boards omit raw keys. Keep the result's full address indexes private. Never log them or serialize the Phase 1 input. Hashes are stable and can be guessed for low-entropy keys. Mark sensitive inputs in Terraform. Unmarked secrets disguised as ordinary identifiers or display names cannot reliably be recognized.

The evaluator propagates `TerraformAttribute.usesInstanceKey` through templates, object fields and selections, including string-set `each.value` and map values equal to their key. Keep key-derived text out of titles, subtitles and Shape Data. The Availability Zone field accepts a validated zone identifier for AZ-keyed subnets. Non-key map values remain eligible for display after the usual checks. Saved documents, previews and exports share the sanitized board. These protections apply to new imports and do not change previously saved diagrams.

### Relationships and layout

- Containment follows direct VPC and subnet references, including selected nested network blocks and DB/cache subnet groups. Shared resources sit at the common VPC level. Partial subnet lists can leave placement unknown. Endpoint access and security group assignment confer no containment.
- Architecture View excludes references from attributes with unresolved conditions and from resources with unresolved repetition, including references to placeholder instances. This applies to containment, subnet membership, route classification, forwarding and associations. A possible explicit subnet override prevents assuming the main route table. This is conservative at attribute granularity. A list with even one uncertain choice can omit otherwise known members.
- Explicit subnet route table associations override a resolved main table. An IPv4 or IPv6 default route to an internet gateway establishes public styling. A default route to a NAT gateway supplies private evidence. Ambiguous or absent evidence leaves neutral styling. Subnet names and public IP flags have no effect.
- Forwarding listeners, registered targets, ECS/Auto Scaling target groups and CDN origins provide traffic direction. DNS references, security assignments, peering and route associations use neutral dependency lines. Shared placement creates no links. Dependency mode uses open arrows from consumer to prerequisite. Both modes skip self-links, unresolved targets and duplicate ordered pairs.
- `TerraformLayout` packs siblings by architecture tier or by native AutoLayoutEngine column in dependency mode. It sorts addresses for repeatability, splits large columns, sizes zones bottom-up with header clearance, and translates to world coordinates. Native orthogonal routing runs on display and export. Geometry provides ordinary canvas containment. There is no persistent Terraform parent hierarchy in the document.
- Layout is heuristic. Dense dependency graphs can cross zone boundaries and very long identifiers can widen cards. Static references cannot prove runtime reachability, resolve arbitrary provider IDs or fully interpret runtime conditions, listener rules or dynamic blocks. Supporting resources without resolvable endpoints remain in the accounting sets. Cancellation is cooperative between records and zones.

### Phase 2.5 — generated diagram styling

- Validated configured names take priority. Generated names add concise service or AZ suffixes. Duplicate titles use one-based count numbers, a short allowlist of deployment roles or stable address-order numbering. Text is measured after disambiguation. Shape Data identities retain the Phase 2 privacy rules.
- In automatically arranged architecture views, subnets with known AZs share horizontal rows within each VPC. Tier columns stack uneven content locally. Shared services occupy a gap within their AZ span. Missing AZs, flat diagrams and dependency views retain the compact layout.
- Route evidence controls public green styling. Typed membership supplies purple application and orange database tiers independently of network access. Ambiguous tiers stay gray. Text and Shape Data preserve the distinction. Security resources use red.
- Dashed, arrowless links identify route table associations and two-subnet membership. For larger memberships, the subtitle and Shape Data replace lines that could cross intermediate zone headers. A DB subnet group describes placement options. Only an explicit DB instance multi_az Boolean adds Multi-AZ status. Visible security group ingress and egress permissions use labeled dashed lines. Solid arrows retain forwarding semantics.

### Verification

Run `swift test` from the root. To regenerate [the sample board](Samples/ThreeTier.infracanvas), [light PNG](Samples/ThreeTier.png) and [dark PNG](Samples/ThreeTier-Dark.png) through BoardStore and BoardExportRenderer, run the following from the repository root.

```sh
mkdir -p Docs/Samples
TERRAFORM_SAMPLE_DIR="$PWD/Docs/Samples" swift test --filter TerraformDiagramTests.testDocumentAndPreview
```

The 23-instance example produces 14 nodes, six collapsed associations and three filtered security groups. The database has no inferred application traffic edge. The app and DB subnets have visual tiers and unknown network accessibility. Compare the preserved [Phase 2 preview](Samples/ThreeTier-Phase2.png) with the [updated diagram](Samples/ThreeTier.png).


### Workflow verification

Run `swift test --filter Terraform`. To render the native sheet and canvas in offscreen AppKit hosts, run `TERRAFORM_UI_SAMPLES="$PWD/Docs/Samples/Import" swift test --filter TerraformWorkflowTests.testImportSnapshots`. These captures omit menu bars and window chrome. For interactive testing, use the [quick start](../README.md#import-a-terraform-configuration) and exercise each destination, cancellation, undo, redo and save/reopen.

### Proposed changelog entry

Import local Terraform files or project folders as editable diagrams. Preview AWS architecture or Terraform dependencies, review warnings and add the result to a new document, a new page or your current board. Works offline without Terraform or cloud credentials.
