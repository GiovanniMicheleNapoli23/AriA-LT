//
//  DailyStopTests.swift
//  AriaLiteTests
//
//  Created by Giovanni Michele on 09/12/26.
//
//  Lo stop giornaliero (contratto "Trial settings on the phone apps", §5): il 402 `spend_cap_reached` si riconosce da
//  `error.type` e porta `error.details {resets_at, on_trial}`; le parole si scrivono dal codice e dai dettagli, con
//  l'ora e la data in UTC (mai nel fuso della persona); la chat tratta il rifiuto come definitivo e non riprova.
//

import Foundation
import Testing
@testable import AriaLite

/// Il corpo del contratto, §5.
private let stopBody = #"""
{
  "error": {
    "type": "spend_cap_reached",
    "message": "The spending limit for this billing cycle has been reached. Usage within the included allowance still works.",
    "code": 402,
    "request_id": "r",
    "details": { "resets_at": "2026-12-04T00:00:00Z", "on_trial": true }
  }
}
"""#

@Suite("Daily stop model")
struct DailyStopModelTests {
    private let english = UsageFixture.english
    private let reset = AriaDate.parse("2026-12-04T00:00:00Z")!

    private func error(_ status: Int, _ body: String) -> AriaError? {
        let response = HTTPURLResponse(url: URL(string: "https://api.test/v1/responses")!, statusCode: status,
                                       httpVersion: nil, headerFields: nil)!
        do {
            try AriaHTTP.check(response, Data(body.utf8))
            return nil
        } catch {
            return error as? AriaError
        }
    }

    // MARK: Lettura

    @Test func theStopCarriesTheResetTimeAndTheTrialFlag() {
        guard case .spendCapReached(let stop)? = error(402, stopBody) else {
            Issue.record("atteso .spendCapReached")
            return
        }
        #expect(stop == AriaSpendCapStop(resetsAt: reset, onTrial: true))
    }

    @Test func aStopWithoutDetailsIsStillAStop() {
        guard case .spendCapReached(let stop)? = error(402, #"{"error":{"type":"spend_cap_reached","code":402}}"#) else {
            Issue.record("atteso .spendCapReached")
            return
        }
        #expect(stop.resetsAt == nil && stop.onTrial == nil)
    }

    @Test func theThreeRefusalsAreToldApartByTheirCodeNotByTheStatus() {
        // Regola 2: tre 402 diversi. Il blocco e lo spazio pieno da `detail.code`, lo stop da `error.type`.
        if case .trialEnded? = error(402, #"{"error":{"type":"http_error","code":402},"detail":{"code":"trial_ended"}}"#) {} else {
            Issue.record("atteso il blocco")
        }
        if case .storageFull? = error(402, #"{"error":{"type":"http_error","code":402},"detail":{"code":"storage_full"}}"#) {} else {
            Issue.record("atteso lo spazio pieno")
        }
        if case .spendCapReached? = error(402, stopBody) {} else { Issue.record("atteso lo stop") }
        if case .http(402, _)? = error(402, #"{"detail":"Payment required"}"#) {} else {
            Issue.record("un 402 senza codice resta un errore HTTP")
        }
        // Né lo stato da solo né il codice su un altro stato: lo stop è il 402 con quel `error.type`.
        if case .spendCapReached? = error(500, #"{"error":{"type":"spend_cap_reached","code":500}}"#) { Issue.record("non è lo stop") }
    }

    @Test func aPlanNotOnSaleIsItsOwnError() {
        if case .planNotOnSale? = error(422, #"{"error":{"type":"http_error","code":422},"detail":{"code":"plan_not_on_sale","message":"x"}}"#) {} else {
            Issue.record("atteso .planNotOnSale")
        }
    }

    @Test func theAllowanceCarriesTodaysResetTime() throws {
        let allowance = try UsageFixture.allowance(top: ["today": ["credits": "12.5", "resets_at": "2026-12-04T00:00:00Z"]])
        #expect(allowance.todayResetsAt == reset)
        #expect(allowance.todayCredits == UsageFixture.d("12.5"))
    }

    // MARK: Parole

    @Test func aTrialsStopSaysWhenTodaysCreditsStartAgainInUTC() {
        let words = AriaSpendCapWords.make(stop: AriaSpendCapStop(resetsAt: reset, onTrial: true), locale: english)

        #expect(words.isTrialDayStop)
        #expect(words.title == "Today's credits are used up")
        #expect(words.body == "This request did not run and nothing was charged. Today's credits start again at 00:00 UTC on December 4.")
        #expect(words.restart == "Today's credits start again at 00:00 UTC on December 4.")
        #expect(words.nextStep == nil, "il limite di una prova non si alza")
    }

    @Test func theTimeIsNeverShiftedIntoThePhonesZone() {
        // 23:30 UTC del 3 dicembre: a Roma è già il 4, a Los Angeles è ancora pomeriggio del 3. Si scrive sempre UTC.
        let late = AriaDate.parse("2026-12-03T23:30:00Z")!
        #expect(AriaUsageDay.utcTime(late) == "23:30")
        #expect(AriaUsageDay.long(late, locale: english) == "December 3")
        #expect(AriaUsageDay.utcTime(reset) == "00:00")
    }

    @Test func aTrialOnAPoolPlanIsTheCyclesStopNotADailyOne() throws {
        let pool = try UsageFixture.allowance(top: ["mode": "pool"], period: ["resets_at": "2027-01-01T00:00:00Z"])
        let words = AriaSpendCapWords.make(stop: AriaSpendCapStop(resetsAt: nil, onTrial: true), allowance: pool, locale: english)

        #expect(!words.isTrialDayStop)
        #expect(words.title == "Monthly spending limit reached")
        #expect(words.body == "This cycle's included credits are used up, so this request did not run and nothing was charged. Usage within the included credits still works: they start again on January 1.")
    }

    @Test func aTrialStopWithoutATimeFallsBackToThePaidBody() {
        let words = AriaSpendCapWords.make(stop: AriaSpendCapStop(onTrial: true), locale: english)

        #expect(words.title == "Today's credits are used up")
        #expect(words.body == "Today's included credits are used up, so this request did not run and nothing was charged. Usage within the daily credits still works: they start again at 00:00 UTC.")
        #expect(words.restart == nil)
    }

    @Test func aBareCodeTakesTheTimeFromTheAllowanceAndTheTrialFromTheConfig() throws {
        // Un turno già in streaming porta solo il codice: l'ora è `today.resets_at`, "in prova" lo dice la config.
        let allowance = try UsageFixture.allowance(top: ["today": ["credits": "1", "resets_at": "2026-12-04T00:00:00Z"]])
        let config = try UsageFixture.decode(AriaUsageConfig.self, #"{"trial":{"ends_on":"2026-12-14","days_left":9}}"#)
        let words = AriaSpendCapWords.make(stop: AriaSpendCapStop(), allowance: allowance, config: config, locale: english)

        #expect(words.isTrialDayStop)
        #expect(words.restart == "Today's credits start again at 00:00 UTC on December 4.")
    }

    @Test func aPaidPlansStopAsksAnOwnerOnlyThoseWhoCannotRaiseTheLimit() throws {
        let member = try UsageFixture.decode(AriaUsageConfig.self, #"{"can_manage_plan":false}"#)
        let owner = try UsageFixture.decode(AriaUsageConfig.self, #"{"can_manage_plan":true}"#)
        let stop = AriaSpendCapStop(resetsAt: reset, onTrial: false)

        let forMember = AriaSpendCapWords.make(stop: stop, config: member, locale: english)
        #expect(forMember.title == "Monthly spending limit reached")
        #expect(forMember.nextStep == "Ask an owner to raise the limit.")
        #expect(forMember.sentence.hasSuffix("they start again at 00:00 UTC. Ask an owner to raise the limit."))
        #expect(AriaSpendCapWords.make(stop: stop, config: owner, locale: english).nextStep == nil)
        #expect(AriaSpendCapWords.make(stop: stop, locale: english).nextStep == nil, "senza config non si sa: niente frase")
    }

    @Test func theServersMessageIsNeverShown() {
        let text = AriaError.spendCapReached(AriaSpendCapStop(resetsAt: reset, onTrial: true)).localizedDescription
        #expect(!text.contains("billing cycle"))
        #expect(text.hasPrefix("Today's credits are used up. "))
    }
}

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
    @Suite("Daily stop in the chat")
    struct DailyStopChat {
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

        @Test func aRefusedTurnIsFinalWithTheStopsWordsAndNoGlobalError() async throws {
            let (chat, backend) = try await freshChat()
            let model = AriaAgentChatViewModel(chat: chat, backend: backend)
            server.route("POST /v1/responses", .json(stopBody, status: 402))

            chat.send("a")
            #expect(await finished(chat))

            let reply = try #require(chat.messages.last)
            let expected = backend.spendCapWords(for: AriaSpendCapStop(resetsAt: AriaDate.parse("2026-12-04T00:00:00Z"), onTrial: true))
            #expect(expected.isTrialDayStop)
            #expect(reply.error == expected.sentence)
            #expect(reply.error?.contains("UTC") == true)
            #expect(reply.errorIsFinal)
            #expect(server.calls("POST /v1/responses").count == 1, "nessun nuovo tentativo")
            #expect(model.failedTurn == nil && !model.canRetry, "niente Riprova")
            #expect(chat.lastError == nil, "nessun banner d'errore")
            #expect(chat.warning == nil, "il testo sta già sulla risposta")
            #expect(backend.lastError == nil, "mai l'errore globale")
        }

        @Test func aRefusedVoteIsRevertedAndSaysTheStopInAGrayWarning() async throws {
            let (chat, backend) = try await freshChat()
            server.route("POST /v1/responses", answer("resp_1", "Ciao"))
            chat.send("a")
            #expect(await finished(chat))
            let reply = try #require(chat.messages.last)
            server.route("POST /v1/chat/sessions/\(chat.sessionId)/feedback/answer", .json(stopBody, status: 402))

            chat.vote(reply.id, .up)
            #expect(await TestEnv.waitUntil { chat.warning != nil })

            #expect(chat.warning?.hasPrefix("Today's credits are used up") == true)
            #expect(chat.messages.last?.vote == nil, "il pollice torna com'era")
            #expect(chat.lastError == nil)
            #expect(backend.lastError == nil)
        }

        @Test func theWordsDoNotDependOnThePhonesTimeZone() async throws {
            // A ovest di UTC le 00:00 UTC del 4 sono ancora il 3: il testo dice sempre il 4 alle 00:00 UTC.
            let saved = NSTimeZone.default
            NSTimeZone.default = TimeZone(identifier: "America/Los_Angeles")!
            defer { NSTimeZone.default = saved }

            let words = AriaSpendCapWords.make(stop: AriaSpendCapStop(resetsAt: AriaDate.parse("2026-12-04T00:00:00Z"), onTrial: true),
                                               locale: Locale(identifier: "en_US"))

            #expect(words.restart == "Today's credits start again at 00:00 UTC on December 4.")
        }
    }
}
