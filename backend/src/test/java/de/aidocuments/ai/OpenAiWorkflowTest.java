package de.aidocuments.ai;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.anyFloat;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ObjectNode;
import com.sun.net.httpserver.HttpServer;
import de.aidocuments.document.AiSearchService;
import de.aidocuments.document.DocumentFacets;
import de.aidocuments.document.PdfExtractor;
import de.aidocuments.i18n.Msg;
import de.aidocuments.settings.AiSettingsService;
import de.aidocuments.settings.AiSettingsService.Effective;
import de.aidocuments.settings.AiSettingsService.KeySource;
import de.aidocuments.settings.LlmProvider;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.time.LocalDate;
import java.util.Collections;
import java.util.List;
import java.util.Queue;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.stream.Stream;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.Arguments;
import org.junit.jupiter.params.provider.CsvSource;
import org.junit.jupiter.params.provider.MethodSource;
import org.junit.jupiter.params.provider.ValueSource;

/** Analyse, Suche und Verbindungsprüfung über die echte HTTP-Schnittstelle mit einem lokalen Stellvertreter. */
class OpenAiWorkflowTest {

    private static final ObjectMapper JSON = new ObjectMapper();
    private static final String SOL = "gpt-6.2-sol";
    private static final String KEY = "kuenstlicher-testschluessel";
    private static final String COMPLETIONS = "POST /v1/chat/completions";
    private static final String ANALYSIS_SCHEMA = "dokument_erschliessen";
    private static final String INVOICE = "Testwerk GmbH – Rechnung T-42 vom 14.03.2025 über 23,50 EUR.";
    private static final String ANALYSIS = """
            {"title":"Rechnung T-42","summary":"Testwerk stellt 23,50 EUR in Rechnung.","category":"Rechnung",
             "correspondent":"Testwerk GmbH","documentDate":"2025-03-14","language":"de",
             "tags":["rechnung","testwerk"],"keyFacts":[{"label":"Betrag","value":"23,50 EUR"}],
             "appointments":[{"title":"Zahlungsfrist","date":"2025-04-04","time":"","location":""}],"fullText":""}
            """;

    private record Request(String route, String authorization, JsonNode body) {
    }

    private record Response(int status, String body) {
    }

    private final Queue<Response> completions = new ConcurrentLinkedQueue<>();
    private final List<Request> requests = new CopyOnWriteArrayList<>();
    private HttpServer server;

    @BeforeEach
    void startServer() throws Exception {
        server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/", exchange -> {
            try (exchange) {
                String route = exchange.getRequestMethod() + " " + exchange.getRequestURI().getPath();
                byte[] body = exchange.getRequestBody().readAllBytes();
                requests.add(new Request(route, exchange.getRequestHeaders().getFirst("Authorization"),
                        body.length == 0 ? null : JSON.readTree(body)));
                Response response = switch (route) {
                    case COMPLETIONS -> completions.poll();
                    case "GET /v1/models" -> new Response(200, """
                            {"object":"list","data":[{"id":"other-model"},{"id":"gpt-6.2-sol"}]}
                            """);
                    case "GET /v1/models/claude-test" -> new Response(200, """
                            {"id":"claude-test","type":"model","display_name":"Claude Test",
                             "created_at":"2025-03-14T00:00:00Z"}
                            """);
                    default -> null;
                };
                if (response == null) {
                    response = new Response(404, "{\"error\":{\"message\":\"Unexpected request\"}}");
                }
                byte[] bytes = response.body().getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().set("Content-Type", "application/json");
                exchange.sendResponseHeaders(response.status(), bytes.length);
                exchange.getResponseBody().write(bytes);
            }
        });
        server.start();
    }

    @AfterEach
    void stopServer() {
        server.stop(0);
    }

    @ParameterizedTest
    @ValueSource(strings = {SOL, SOL + "-2026-12-15"})
    void solAnalyzesADocumentFromStructuredMessageContent(String model) throws Exception {
        respond(200, textReply("stop", ANALYSIS));

        AiAnalysisService.Result result = service(LlmProvider.OPENAI, model).analyze(textDocument());

        assertThat(result.analysis().title()).isEqualTo("Rechnung T-42");
        assertThat(result.analysis().documentDate()).isEqualTo("2025-03-14");
        assertThat(result.analysis().tags()).containsExactly("rechnung", "testwerk");
        assertThat(result.analysis().keyFacts()).containsExactly(new DocumentAnalysis.Fact("Betrag", "23,50 EUR"));
        assertThat(result.analysis().appointments()).containsExactly(
                new DocumentAnalysis.Appointment("Zahlungsfrist", "2025-04-04", "", ""));
        assertThat(result.notes()).isEmpty();
        assertThat(requests).extracting(Request::route).containsExactly(COMPLETIONS);
        Request sent = requests.getFirst();
        assertThat(sent.authorization()).isEqualTo("Bearer " + KEY);
        assertThat(sent.body().path("model").asText()).isEqualTo(model);
        assertThat(sent.body().path("max_completion_tokens").asLong()).isPositive();
        assertThat(sent.body().has("max_tokens")).isFalse();
        assertThat(sent.body().at("/messages/0/content").asText()).contains("JSON-Objekt");
        assertThat(sent.body().at("/messages/1/content").toString()).contains(INVOICE).doesNotContain("Werkzeugs");
        JsonNode schema = strictSchema(sent.body(), ANALYSIS_SCHEMA);
        assertThat(schema.path("required")).extracting(JsonNode::asText).containsExactlyInAnyOrder(
                "title", "summary", "category", "correspondent", "documentDate", "language", "tags", "keyFacts",
                "appointments", "fullText");
        JsonNode event = schema.at("/properties/appointments/items");
        assertThat(event.path("required")).extracting(JsonNode::asText)
                .containsExactlyInAnyOrder("title", "date", "time", "location");
        assertThat(event.path("additionalProperties")).isEqualTo(JSON.getNodeFactory().booleanNode(false));
        JsonNode fact = schema.at("/properties/keyFacts/items");
        assertThat(fact.path("required")).extracting(JsonNode::asText).containsExactlyInAnyOrder("label", "value");
        assertThat(fact.path("additionalProperties")).isEqualTo(JSON.getNodeFactory().booleanNode(false));
    }

    @Test
    void appointmentScanOnlyRequestsAppointmentsAndIncludesTheEndOfLongTexts() throws Exception {
        respond(200, textReply("stop", "{\"appointments\":[]}"));
        respond(200, textReply("stop", """
                {"appointments":[{"title":"Abgabe","date":"2028-02-29","time":"09:00","location":""}]}
                """));
        Effective config = effective(LlmProvider.OPENAI, SOL);
        var result = service(LlmProvider.OPENAI, SOL).findAppointments(config,
                "x".repeat(150_000) + "Abgabe am 29.02.2028 um 09:00", Path.of("archiv.pdf"), 1, false);
        assertThat(result).containsExactly(new DocumentAnalysis.Appointment("Abgabe", "2028-02-29", "09:00", ""));
        assertThat(requests).hasSize(2);
        for (Request sent : requests) {
            JsonNode schema = strictSchema(sent.body(), "termine_erfassen");
            assertThat(schema.path("properties").size()).isOne();
            assertThat(schema.path("required")).extracting(JsonNode::asText).containsExactly("appointments");
        }
        assertThat(requests.getLast().body().at("/messages/1/content").toString()).contains("Abgabe am 29.02.2028");
    }

    @Test
    void appointmentScanReadsAllImageBlocksAndRejectsAnIncompleteFinalBlock() throws Exception {
        Path file = Path.of("archiv.pdf");
        PdfExtractor pdf = mock(PdfExtractor.class);
        byte[] image = {1, 2, 3};
        when(pdf.renderPagesAsJpeg(eq(file), eq(0), anyInt(), anyFloat()))
                .thenReturn(Collections.nCopies(8, image));
        when(pdf.renderPagesAsJpeg(eq(file), eq(8), anyInt(), anyFloat())).thenReturn(List.of(image));
        respond(200, textReply("stop", ANALYSIS));
        respond(200, textReply("length", "{\"appointments\":["));
        Effective config = effective(LlmProvider.OPENAI, SOL);
        var ai = service(LlmProvider.OPENAI, SOL, pdf);
        assertThatThrownBy(() -> ai.findAppointments(config, "", file, 9, false)).isInstanceOf(AiException.class);
        assertThat(requests).hasSize(2);
        assertThat(requests.getLast().body().at("/messages/1/content/0/image_url/url").asText())
                .isEqualTo("data:image/jpeg;base64,AQID");
    }

    @ParameterizedTest
    @ValueSource(strings = {"{}", "kein JSON", "{\"appointments\":[{\"date\":\"2028-02-31\",\"title\":\"X\"}]}"})
    void appointmentScanDoesNotTreatMalformedAnswersAsSuccess(String answer) {
        respond(200, textReply("stop", answer));
        var ai = service(LlmProvider.OPENAI, SOL);
        assertThatThrownBy(() -> ai.findAppointments(effective(LlmProvider.OPENAI, SOL),
                "Kurzer OCR-Text", Path.of("archiv.pdf"), 1, true)).isInstanceOf(AiException.class);
        assertThat(requests).hasSize(1);
    }

    @Test
    void solTranscribesScanBlocksThroughStructuredMultimodalRequests() throws Exception {
        Path file = Path.of("testscan.pdf");
        PdfExtractor pdf = mock(PdfExtractor.class);
        byte[] image = {1, 2, 3};
        when(pdf.renderPagesAsJpeg(eq(file), eq(0), anyInt(), anyFloat()))
                .thenReturn(Collections.nCopies(8, image));
        when(pdf.renderPagesAsJpeg(eq(file), eq(8), anyInt(), anyFloat())).thenReturn(List.of(image));
        respond(200, textReply("stop", "{\"text\":\"Erster Seitenblock\"}"));
        respond(200, textReply("stop", "{\"text\":\"Letzte Seite\"}"));
        respond(200, textReply("stop", ANALYSIS));

        AiAnalysisService.Result result = service(LlmProvider.OPENAI, SOL, pdf).analyze(
                new AiAnalysisService.Request(file, "testscan.pdf", 1024, 9, "", true, null, null, List.of(), List.of()));

        assertThat(result.transcribed()).isTrue();
        assertThat(result.analysis().appointments()).hasSize(1);
        assertThat(result.analysis().fullText()).isEqualTo("Erster Seitenblock\n\nLetzte Seite");
        assertThat(requests).extracting(Request::route).containsExactly(COMPLETIONS, COMPLETIONS, COMPLETIONS);
        for (Request sent : requests.subList(0, 2)) {
            assertThat(strictSchema(sent.body(), "seiten_abschreiben").path("required"))
                    .extracting(JsonNode::asText).containsExactly("text");
            assertThat(sent.body().at("/messages/1/content/0/image_url/url").asText())
                    .isEqualTo("data:image/jpeg;base64,AQID");
            assertThat(sent.body().at("/messages/1/content").toString()).doesNotContain("Werkzeugs");
        }
        JsonNode analysis = requests.getLast().body();
        strictSchema(analysis, ANALYSIS_SCHEMA);
        assertThat(analysis.at("/messages/1/content").toString()).contains("Erster Seitenblock", "Letzte Seite");
    }

    @Test
    void solInterpretsDocumentSearchFromStructuredMessageContent() throws Exception {
        respond(200, textReply("stop", """
                {"text":"","category":"Rechnung","correspondent":"","tags":[],"from":"2025-01-01","to":"2025-12-31"}
                """));
        AiSearchService search = new AiSearchService(service(LlmProvider.OPENAI, SOL), mock(DocumentFacets.class));

        AiSearchService.Interpretation result = search.interpret("Rechnungen aus dem Jahr 2025");

        assertThat(result.category()).isEqualTo("Rechnung");
        assertThat(result.from()).isEqualTo(LocalDate.of(2025, 1, 1));
        assertThat(result.to()).isEqualTo(LocalDate.of(2025, 12, 31));
        assertThat(requests).extracting(Request::route).containsExactly(COMPLETIONS);
        JsonNode sent = requests.getFirst().body();
        JsonNode schema = strictSchema(sent, "suche_ausfuehren");
        assertThat(schema.path("required")).extracting(JsonNode::asText)
                .containsExactlyInAnyOrder("text", "category", "correspondent", "tags", "from", "to");
        assertThat(sent.at("/messages/0/content").asText()).doesNotContain("Werkzeug suche_ausfuehren");
        assertThat(sent.at("/messages/1/content").toString()).contains("Rechnungen aus dem Jahr 2025");
    }

    @Test
    void solConnectionProbeAnalyzesSyntheticTextWithoutConsultingTheModelList() throws Exception {
        respond(200, textReply("stop", ANALYSIS));

        Msg result = service(LlmProvider.OPENAI, SOL).testConnection();

        assertThat(result).isEqualTo(Msg.of("ai.test.modelAnswers", SOL));
        assertThat(requests).extracting(Request::route).containsExactly(COMPLETIONS);
        Request sent = requests.getFirst();
        assertThat(sent.authorization()).isEqualTo("Bearer " + KEY);
        assertThat(sent.body().path("model").asText()).isEqualTo(SOL);
        assertThat(sent.body().path("max_completion_tokens").asLong()).isPositive().isLessThan(16000);
        assertThat(sent.body().has("max_tokens")).isFalse();
        assertThat(sent.body().at("/messages/1/content").toString()).contains("<dokument>", "Rechnung");
        strictSchema(sent.body(), ANALYSIS_SCHEMA);
    }

    @ParameterizedTest(name = "{0}")
    @MethodSource("unusableCompletions")
    void solConnectionProbeRejectsUnusableHttp200Responses(String scenario, String reply, String key) {
        respond(200, reply);

        assertThatThrownBy(() -> service(LlmProvider.OPENAI, SOL).testConnection())
                .isInstanceOfSatisfying(AiException.class, error -> assertThat(error.msg().key()).isEqualTo(key));

        assertThat(requests).extracting(Request::route).containsExactly(COMPLETIONS);
    }

    private static Stream<Arguments> unusableCompletions() {
        return Stream.of(
                Arguments.of("empty response object", "{}", "ai.error.noAnswer"),
                Arguments.of("HTML response", "<html>Proxy page</html>", "ai.error.rejected"),
                Arguments.of("model list instead of a completion", "{\"data\":[{\"id\":\"gpt-6.2-sol\"}]}",
                        "ai.error.noAnswer"),
                Arguments.of("plain acknowledgement", textReply("stop", "OK"), "ai.error.noAnswer"),
                Arguments.of("tool use instead of structured content", toolReply(), "ai.error.noAnswer"),
                Arguments.of("empty analysis", textReply("stop", "{}"), "ai.error.noAnswer"),
                Arguments.of("analysis with trailing content", textReply("stop", ANALYSIS + "{}"), "ai.error.noAnswer"),
                Arguments.of("missing required field", textReply("stop", ANALYSIS.replace(",\"fullText\":\"\"", "")),
                        "ai.error.noAnswer"),
                Arguments.of("invalid nested field type", textReply("stop", ANALYSIS.replace("\"23,50 EUR\"", "23.5")),
                        "ai.error.noAnswer"),
                Arguments.of("wrong document category", textReply("stop", ANALYSIS.replace("\"Rechnung\"", "\"Vertrag\"")),
                        "ai.error.noAnswer"),
                Arguments.of("refusal with plausible content", refusedReply(), "ai.error.refusedWithReason"),
                Arguments.of("aborted despite plausible content", textReply("length", ANALYSIS), "ai.error.truncated"),
                Arguments.of("filtered despite plausible content", textReply("content_filter", ANALYSIS), "ai.error.refused"));
    }

    @ParameterizedTest
    @CsvSource({"400,ai.error.rejected", "401,ai.error.unauthorized", "403,ai.error.forbidden",
            "404,ai.error.notFoundOpenAi", "429,ai.error.quotaExhausted", "503,ai.error.serverError"})
    void solConnectionProbeRejectsCompletionErrorsEvenWhenTheModelIsListed(int status, String key) {
        respond(status, "{\"error\":{\"message\":\"Synthetic API error\"}}");

        assertThatThrownBy(() -> service(LlmProvider.OPENAI, SOL).testConnection())
                .isInstanceOfSatisfying(AiException.class, error -> assertThat(error.msg().key()).isEqualTo(key));

        assertThat(requests).extracting(Request::route).containsExactly(COMPLETIONS);
    }

    @ParameterizedTest
    @CsvSource({"OPENAI,gpt-4.1-mini,max_completion_tokens", "MOONSHOT,kimi-test,max_tokens",
            "LM_STUDIO,local-test,max_tokens", "OPENAI_COMPATIBLE,gpt-6.2-sol,max_tokens"})
    void otherChatCompletionsModelsKeepTheirToolContract(LlmProvider provider, String model, String tokenField)
            throws Exception {
        respond(200, toolReply());
        respond(200, toolReply());
        AiAnalysisService service = service(provider, model);

        assertThat(service.analyze(textDocument()).analysis().category()).isEqualTo("Rechnung");
        assertThat(service.testConnection()).isEqualTo(Msg.of("ai.test.modelAnswers", model));

        assertThat(requests).extracting(Request::route).containsExactly(COMPLETIONS, COMPLETIONS);
        assertThat(requests).allSatisfy(sent -> {
            assertThat(sent.authorization()).isEqualTo(provider.requiresApiKey() ? "Bearer " + KEY : null);
            JsonNode body = sent.body();
            assertThat(body.path("model").asText()).isEqualTo(model);
            assertThat(body.path(tokenField).asLong()).isPositive();
            assertThat(body.has("response_format")).isFalse();
            assertThat(body.at("/tools/0/function/name").asText()).isEqualTo(ANALYSIS_SCHEMA);
            assertThat(body.path("tool_choice").asText()).isEqualTo("auto");
        });
    }

    @Test
    void modelSelectionStillReadsTheModelList() {
        assertThat(service(LlmProvider.OPENAI, SOL).availableModels()).containsExactly(SOL, "other-model");
        assertThat(requests).extracting(Request::route).containsExactly("GET /v1/models");
    }

    @Test
    void anthropicConnectionProbeKeepsItsModelLookup() throws Exception {
        assertThat(service(LlmProvider.ANTHROPIC, "claude-test").testConnection())
                .isEqualTo(Msg.of("ai.test.modelKnown", "claude-test"));
        assertThat(requests).extracting(Request::route).containsExactly("GET /v1/models/claude-test");
    }

    private AiAnalysisService service(LlmProvider provider, String model) {
        return service(provider, model, new PdfExtractor());
    }

    private AiAnalysisService service(LlmProvider provider, String model, PdfExtractor pdf) {
        AiSettingsService settings = mock(AiSettingsService.class);
        when(settings.current()).thenReturn(effective(provider, model));
        return new AiAnalysisService(settings, pdf);
    }

    private Effective effective(LlmProvider provider, String model) {
        String baseUrl = "http://127.0.0.1:" + server.getAddress().getPort();
        if (provider.protocol() == LlmProvider.Protocol.OPENAI) {
            baseUrl += "/v1";
        }
        String key = provider.requiresApiKey() ? KEY : "";
        return new Effective(provider, baseUrl, key,
                key.isEmpty() ? KeySource.NONE : KeySource.SETTINGS, model, "medium", "Deutsch", true, false, false);
    }

    private void respond(int status, String body) {
        completions.add(new Response(status, body));
    }

    private static JsonNode strictSchema(JsonNode body, String name) {
        assertThat(body.has("tools")).isFalse();
        assertThat(body.has("tool_choice")).isFalse();
        assertThat(body.at("/response_format/type").asText()).isEqualTo("json_schema");
        JsonNode format = body.at("/response_format/json_schema");
        assertThat(format.path("name").asText()).isEqualTo(name);
        assertThat(format.path("strict")).isEqualTo(JSON.getNodeFactory().booleanNode(true));
        JsonNode schema = format.path("schema");
        assertThat(schema.path("type").asText()).isEqualTo("object");
        assertThat(schema.path("additionalProperties")).isEqualTo(JSON.getNodeFactory().booleanNode(false));
        return schema;
    }

    private static String textReply(String finishReason, String content) {
        ObjectNode response = JSON.createObjectNode();
        message(response, finishReason).put("content", content);
        return response.toString();
    }

    private static String refusedReply() {
        ObjectNode response = JSON.createObjectNode();
        message(response, "stop").put("content", ANALYSIS).put("refusal", "Synthetic refusal");
        return response.toString();
    }

    private static String toolReply() {
        ObjectNode response = JSON.createObjectNode();
        message(response, "tool_calls").putNull("content").putArray("tool_calls").addObject()
                .put("type", "function").putObject("function").put("name", ANALYSIS_SCHEMA).put("arguments", ANALYSIS);
        return response.toString();
    }

    private static ObjectNode message(ObjectNode response, String finishReason) {
        return response.putArray("choices").addObject().put("finish_reason", finishReason)
                .putObject("message").put("role", "assistant");
    }

    private static AiAnalysisService.Request textDocument() {
        return new AiAnalysisService.Request(Path.of("testrechnung.pdf"), "testrechnung.pdf", 1024, 1,
                INVOICE, false, null, null, List.of(), List.of());
    }
}
