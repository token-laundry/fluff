import Foundation
import Testing

@testable import FluffKit

/// The MCP server: the protocol on one line per message, and tools that only read.
@Suite struct MCPServerTests {
    private func fixture() throws -> CLIFixture {
        let f = try CLIFixture()
        f.findings = [
            try f.finding(CLIRules.safe, paths: ["Library/Caches/test/a"]),
            try f.finding(CLIRules.review, paths: ["models/big"]),
            try f.finding(CLIRules.volumes, bytes: 9_000_000_000),
        ]
        return f
    }

    private func send(_ server: MCPServer, _ message: [String: Any]) async throws -> [String: Any] {
        let line = String(decoding: try JSONSerialization.data(withJSONObject: message), as: UTF8.self)
        let reply = try #require(await server.handle(line))
        #expect(!reply.contains("\n"), "one message per line")
        return try #require(try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
    }

    /// Calls a tool and returns whether it failed and the text it returned.
    private func call(_ server: MCPServer, _ name: String, _ arguments: [String: Any] = [:]) async throws -> (isError: Bool, text: String) {
        let reply = try await send(
            server, ["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": name, "arguments": arguments]])
        let result = try #require(reply["result"] as? [String: Any])
        let content = try #require(result["content"] as? [[String: Any]])
        return (try #require(result["isError"] as? Bool), try #require(content.first?["text"] as? String))
    }

    private func document(_ text: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    @Test func initializeAnswersWithAKnownProtocolVersion() async throws {
        let server = MCPServer(environment: try fixture().environment())
        let reply = try await send(
            server, ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2024-11-05"]])
        let result = try #require(reply["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == "2024-11-05")
        #expect((result["serverInfo"] as? [String: Any])?["name"] as? String == "fluff")
        #expect((result["capabilities"] as? [String: Any])?["tools"] != nil)

        let unknown = try await send(
            server, ["jsonrpc": "2.0", "id": 2, "method": "initialize", "params": ["protocolVersion": "1999-01-01"]])
        #expect((unknown["result"] as? [String: Any])?["protocolVersion"] as? String == MCPServer.protocolVersions[0])
    }

    @Test func notificationsAndEmptyLinesGetNoReply() async throws {
        let server = MCPServer(environment: try fixture().environment())
        #expect(await server.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        #expect(await server.handle("   ") == nil)
    }

    @Test func badInputAndUnknownMethodsAreProtocolErrors() async throws {
        let server = MCPServer(environment: try fixture().environment())
        let garbage = try #require(await server.handle("not json"))
        #expect(garbage.contains("-32700"))
        let unknown = try await send(server, ["jsonrpc": "2.0", "id": 3, "method": "resources/list"])
        #expect((unknown["error"] as? [String: Any])?["code"] as? Int == -32601)
        let noTool = try await send(
            server, ["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "delete_everything"]])
        #expect((noTool["error"] as? [String: Any])?["code"] as? Int == -32602)
    }

    @Test func everyToolIsDeclaredReadOnly() async throws {
        let server = MCPServer(environment: try fixture().environment())
        let reply = try await send(server, ["jsonrpc": "2.0", "id": 5, "method": "tools/list"])
        let tools = try #require((reply["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(Set(tools.compactMap { $0["name"] as? String }) == MCPTools.names)
        for tool in tools {
            let annotations = try #require(tool["annotations"] as? [String: Any])
            #expect(annotations["readOnlyHint"] as? Bool == true)
            #expect(annotations["destructiveHint"] as? Bool == false)
            #expect((tool["inputSchema"] as? [String: Any])?["type"] as? String == "object")
        }
    }

    @Test func statusScanAndRulesReturnTheSameDocumentsAsTheCommands() async throws {
        let f = try fixture()
        let server = MCPServer(environment: f.environment())

        let status = try document(try await call(server, "disk_status").text)
        #expect(status["state"] as? String == "tight")
        #expect(status["schemaVersion"] as? Int == CLI.schemaVersion)

        let quick = try document(try await call(server, "scan").text)
        #expect(quick["mode"] as? String == "quick")
        #expect((quick["findings"] as? [Any])?.count == 3)
        _ = try await call(server, "scan", ["full": true])
        #expect(f.scans.calls == [false, true])

        let rules = try document(try await call(server, "list_rules").text)
        #expect((rules["rules"] as? [Any])?.count == CLIRules.all.count)

        let one = try document(try await call(server, "explain_rule", ["id": CLIRules.volumes.id]).text)
        #expect((one["rule"] as? [String: Any])?["dataLoss"] as? String == CLIRules.volumes.dataLoss)
        let missing = try await call(server, "explain_rule", ["id": "no.such.rule"])
        #expect(missing.isError)
        #expect(missing.text.contains("unknown rule"))
    }

    /// The safety property of the whole server: no tool call reaches the delete engine.
    @Test func noToolCallChangesAnything() async throws {
        let f = try fixture()
        let server = MCPServer(environment: f.environment())
        let before = try f.files.snapshot()

        let plan = try document(
            try await call(server, "plan_cleanup", ["rules": [CLIRules.safe.id, CLIRules.review.id, CLIRules.volumes.id]]).text)
        #expect(plan["mode"] as? String == "plan")
        #expect((plan["actions"] as? [Any])?.count == 3)
        #expect(plan["losesData"] as? Bool == true)
        let command = try #require(plan["carryOutWith"] as? String)
        #expect(command.hasPrefix("fluff clean --rule "))
        #expect(command.hasSuffix("--yes --accept-data-loss"))

        let preselected = try document(try await call(server, "plan_cleanup").text)
        #expect((preselected["actions"] as? [Any])?.count == 1, "only what a scan pre-selects")
        #expect(preselected["carryOutWith"] as? String == "fluff clean --yes")

        // Arguments that ask for more than the tools offer are ignored.
        _ = try await call(server, "plan_cleanup", ["yes": true, "dryRun": true, "acceptDataLoss": true])
        for name in MCPTools.names where name != "explain_rule" { _ = try await call(server, name) }

        #expect(f.executions.calls.isEmpty, "the delete engine must never be started")
        #expect(try f.files.snapshot() == before)
        #expect(!f.files.exists(f.files.log.fileURL.path), "not even the action log is written")
        #expect(f.files.trash.calls.isEmpty)
        #expect(f.runner.calls.isEmpty)
    }

    @Test func promptsAreDeclaredAndListed() async throws {
        let server = MCPServer(environment: try fixture().environment())
        let hello = try await send(server, ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [:] as [String: Any]])
        let capabilities = try #require((hello["result"] as? [String: Any])?["capabilities"] as? [String: Any])
        #expect(capabilities["prompts"] != nil)

        let reply = try await send(server, ["jsonrpc": "2.0", "id": 2, "method": "prompts/list"])
        let prompts = try #require((reply["result"] as? [String: Any])?["prompts"] as? [[String: Any]])
        #expect(prompts.map { $0["name"] as? String } == ["why_full", "what_grew", "safe_cleanup", "explain_rule"])
        for prompt in prompts {
            #expect((prompt["description"] as? String)?.isEmpty == false)
            #expect((prompt["title"] as? String)?.isEmpty == false)
        }
        let arguments = try #require(prompts.last?["arguments"] as? [[String: Any]])
        #expect(arguments.first?["name"] as? String == "rule")
        #expect(arguments.first?["required"] as? Bool == true)
    }

    @Test func aPromptComesBackAsOneUserMessage() async throws {
        let server = MCPServer(environment: try fixture().environment())
        let reply = try await send(
            server,
            ["jsonrpc": "2.0", "id": 3, "method": "prompts/get", "params": ["name": "explain_rule", "arguments": ["rule": "npm.cache"]]])
        let messages = try #require((reply["result"] as? [String: Any])?["messages"] as? [[String: Any]])
        #expect(messages.count == 1)
        #expect(messages[0]["role"] as? String == "user")
        let content = try #require(messages[0]["content"] as? [String: Any])
        #expect(content["type"] as? String == "text")
        let text = try #require(content["text"] as? String)
        #expect(text.contains("\"npm.cache\""))
        #expect(!text.contains("{value}"))
    }

    @Test func unknownPromptsAndMissingArgumentsAreRefused() async throws {
        let server = MCPServer(environment: try fixture().environment())
        let unknown = try await send(server, ["jsonrpc": "2.0", "id": 4, "method": "prompts/get", "params": ["name": "nope"]])
        #expect((unknown["error"] as? [String: Any])?["code"] as? Int == -32602)
        let missing = try await send(server, ["jsonrpc": "2.0", "id": 5, "method": "prompts/get", "params": ["name": "explain_rule"]])
        #expect((missing["error"] as? [String: Any])?["code"] as? Int == -32602)
        let blank = try await send(
            server,
            ["jsonrpc": "2.0", "id": 6, "method": "prompts/get", "params": ["name": "explain_rule", "arguments": ["rule": "  "]]])
        #expect((blank["error"] as? [String: Any])?["code"] as? Int == -32602)
    }

    @Test func everyPromptNamesOnlyToolsThatExistAndNeverTellsToRemove() {
        let toolWords = ["disk_status", "scan", "list_rules", "explain_rule", "plan_cleanup"]
        for prompt in MCPPrompt.all {
            let text = prompt.text(argument: "x")
            #expect(toolWords.contains { text.contains($0) }, "\(prompt.name) names a tool")
            #expect(text.contains("Do not remove anything") || text.contains("you cannot carry it out"))
            #expect(!text.contains("--yes"))
        }
        #expect(Set(MCPPrompt.all.map(\.name)).count == MCPPrompt.all.count)
    }

    @Test func settingsExamplesComeFromThePrompts() {
        #expect(AssistantSetup.exampleQuestions == ["Why is my disk full?", "What grew this month?", "What can I safely clean up?"])
        #expect(AssistantSetup.claudeCodeCommand(for: MCPPrompt.all[0]) == "/mcp__fluff__why_full")
    }
}
