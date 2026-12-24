import Foundation
import SwiftParser
import SwiftSyntax

private func unbacktick(_ text: String) -> String {
    if text.hasPrefix("`"), text.hasSuffix("`"), text.count >= 2 {
        return String(text.dropFirst().dropLast())
    }
    return text
}

private final class MinimizedAttrFinder: SyntaxVisitor {
    var found = false

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        if unbacktick(node.baseName.text) == "kAXMinimizedAttribute" {
            found = true
            return .skipChildren
        }
        return .visitChildren
    }

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        if unbacktick(node.declName.baseName.text) == "kAXMinimizedAttribute" {
            found = true
            return .skipChildren
        }
        return .visitChildren
    }
}

private final class FileScanner: SyntaxVisitor {
    let converter: SourceLocationConverter
    var imports: [[String: Any]] = []
    var uncheckedSendable: [Int] = []
    var hideCalls: [Int] = []
    var axMinimizeWrites: [Int] = []

    init(converter: SourceLocationConverter) {
        self.converter = converter
        super.init(viewMode: .sourceAccurate)
    }

    private func line(of node: some SyntaxProtocol) -> Int {
        converter.location(for: node.positionAfterSkippingLeadingTrivia).line
    }

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        if let first = node.path.first {
            let rootMod = unbacktick(first.name.text)
            imports.append(["module": rootMod, "line": line(of: first)])
        }
        return .visitChildren
    }

    override func visit(_ node: AttributedTypeSyntax) -> SyntaxVisitorContinueKind {
        for element in node.attributes {
            guard case .attribute(let attr) = element,
                  let ident = attr.attributeName.as(IdentifierTypeSyntax.self),
                  unbacktick(ident.name.text) == "unchecked"
            else { continue }
            uncheckedSendable.append(line(of: attr))
            break
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        // Zero-arg `.hide()` or `.unhide()` call on any receiver.
        if node.arguments.isEmpty, node.trailingClosure == nil, node.additionalTrailingClosures.isEmpty,
           let member = node.calledExpression.as(MemberAccessExprSyntax.self) {
            let name = unbacktick(member.declName.baseName.text)
            if name == "hide" || name == "unhide" {
                hideCalls.append(line(of: member.declName))
            }
        }

        // `AXUIElementSetAttributeValue(...)` or `<Module>.AXUIElementSetAttributeValue(...)`
        // writing `kAXMinimizedAttribute`.
        let calleeName: String? = if let ref = node.calledExpression.as(DeclReferenceExprSyntax.self) {
            unbacktick(ref.baseName.text)
        } else if let member = node.calledExpression.as(MemberAccessExprSyntax.self) {
            unbacktick(member.declName.baseName.text)
        } else {
            nil
        }

        if calleeName == "AXUIElementSetAttributeValue" {
            let finder = MinimizedAttrFinder(viewMode: .sourceAccurate)
            finder.walk(node.arguments)
            if finder.found {
                axMinimizeWrites.append(line(of: node))
            }
        }
        return .visitChildren
    }
}

@main
struct SwiftSyntaxScan {
    static func main() throws {
        var result: [String: Any] = [:]
        for path in CommandLine.arguments.dropFirst() {
            let source = try String(contentsOfFile: path, encoding: .utf8)
            let tree = Parser.parse(source: source)
            let converter = SourceLocationConverter(fileName: path, tree: tree)
            let scanner = FileScanner(converter: converter)
            scanner.walk(tree)
            result[path] = [
                "imports": scanner.imports,
                "uncheckedSendable": scanner.uncheckedSendable,
                "hideCalls": scanner.hideCalls,
                "axMinimizeWrites": scanner.axMinimizeWrites,
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        FileHandle.standardOutput.write(data)
    }
}
