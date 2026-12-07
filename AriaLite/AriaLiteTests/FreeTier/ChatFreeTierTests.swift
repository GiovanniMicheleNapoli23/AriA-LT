//
//  ChatFreeTierTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 25/11/26.
//
//  La pausa giornaliera della demo nella chat (contratto §5): un turno rifiutato (402 `demo_daily_limit`) finisce
//  senza "Riprova", col testo della pausa e senza errore globale; le chiamate di assistenza della chat (voto,
//  revisione) dicono lo stesso con un avviso grigio, mai col rosso dell'errore.
//

import Foundation
import Testing
@testable import AriaLite

private let pauseBody = #"{"detail":{"code":"demo_daily_limit","resumes_at":"2099-01-01T10:00:00Z"}}"#

private func sse(_ events: [(name: String, data: String)]) -> Reply {
    let text = events.map { "event: \($0.name)\ndata: \($0.data)\n\n" }.joined()
    return Reply(status: 200, headers: ["Content-Type": "text/event-stream"], body: Data(text.utf8))
}

private func answer(_ responseId: String, _ text: String) -> Reply {
    var reply = sse([("response.created", #"{"id":"\#(responseId)"}"#),
                     ("response.output_text.delta", #"{"delta":"\#(text)"}"#),
                     ("response.output_text.done", #"{"text":"\#(text)"}"#),
                     ("response.completed", #"{"status":"completed"}"#)])
    reply.headers["X-Response-ID"] = responseId
    return reply
}

extension BackendTests {
    @Suite("Free plan in the chat")
    struct ChatFreeTier {
        private let server = StubServer.shared

        init() {
            TestEnv.reset()
            AriaAgentChat.turnPollInterval = .milliseconds(10)
            AriaAgentChat.turnPollPatience = 5
            AriaAgentChat.usageBackfillDelay = .milliseconds(10)
        }

        private func finished(_ chat: AriaAgentChat) async -> Bool {
            await TestEnv.waitUntil { !chat.isStreaming }
        }

        private func freshChat() async throws -> (AriaAgentChat, AriaBackend) {
            let backend = try await TestEnv.signedInStore().backend
            let chat = AriaAgentChat(backend: backend, progressStore: AriaTaskProgressStore(inMemory: true))
            return (chat, backend)
        }

        @Test func aRefusedTurnIsFinalWithThePauseTextAndNoGlobalError() async throws {
            let (chat, backend) = try await freshChat()
            let model = AriaAgentChatViewModel(chat: chat, backend: backend)
            server.route("POST /v1/responses", .json(pauseBody, status: 402))

            chat.send("a")
            #expect(await finished(chat))

            let reply = try #require(chat.messages.last)
            let expected = backend.demoPauseText(for: AriaFreeTierRefusal(code: .dailyLimit,
                                                                          resumesAt: AriaDate.parse("2099-01-01T10:00:00Z")))
            #expect(reply.error == expected.sentence)
            #expect(reply.error?.hasPrefix(expected.headline) == true)
            #expect(reply.errorIsFinal)
            #expect(server.calls("POST /v1/responses").count == 1, "nessun nuovo tentativo")
            #expect(model.failedTurn == nil && !model.canRetry, "niente Riprova")
            #expect(chat.lastError == nil, "nessun banner d'errore")
            #expect(chat.warning == nil, "il testo sta già sulla risposta")
            #expect(backend.lastError == nil, "mai l'errore globale")
        }

        @Test func aRefusedVoteIsRevertedAndSaysThePauseInAGrayWarning() async throws {
            let (chat, backend) = try await freshChat()
            server.route("POST /v1/responses", answer("resp_1", "Ciao"))
            chat.send("a")
            #expect(await finished(chat))
            let reply = try #require(chat.messages.last)
            server.route("POST /v1/chat/sessions/\(chat.sessionId)/feedback/answer", .json(pauseBody, status: 402))

            chat.vote(reply.id, .up)
            #expect(await TestEnv.waitUntil { chat.warning != nil })

            let refusal = AriaFreeTierRefusal(code: .dailyLimit, resumesAt: AriaDate.parse("2099-01-01T10:00:00Z"))
            #expect(chat.warning == backend.demoPauseText(for: refusal).sentence)
            #expect(chat.messages.last?.vote == nil, "il pollice torna com'era")
            #expect(chat.lastError == nil)
            #expect(backend.lastError == nil)
        }

        @Test func aRefusedReviewSaysThePauseInsteadOfNotSaved() async throws {
            let (chat, backend) = try await freshChat()
            server.route("POST /v1/chat/sessions/\(chat.sessionId)/review", .json(pauseBody, status: 402))
            let details = [AriaElicitationAnswer(key: "outcome", value: "resolved", text: "Resolved", custom: "")]
            let elicitation = AriaElicitation(id: "e1", question: "Review", allowCustom: false, options: [], submit: "review")

            chat.answer(elicitation, text: "", details: details)
            #expect(await TestEnv.waitUntil { chat.warning != nil || chat.lastError != nil })

            #expect(chat.lastError == nil)
            #expect(chat.warning?.hasPrefix(backend.demoPauseText().headline) == true)
        }
    }
}
