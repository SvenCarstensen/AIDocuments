package de.aidocuments.ai;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.HttpTimeoutException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Base64;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Flow;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

/**
 * Schlanker Client für die OpenAI-Schnittstelle (Chat Completions) – gesprochen von OpenAI, Moonshot,
 * LM Studio und vielen selbst betriebenen Servern. Unterschiede zwischen den Servern werden hier abgefangen.
 */
final class OpenAiChatClient {

    /** Ein Baustein der Nutzernachricht: Text oder ein JPEG-Bild. */
    record Part(String text, byte[] jpeg) {

        static Part text(String text) {
            return new Part(text, null);
        }

        static Part image(byte[] jpeg) {
            return new Part(null, jpeg);
        }
    }

    /**
     * Antwort des Modells: die Argumente des Werkzeugaufrufs (JSON) und/oder Nachrichteninhalt.
     *
     * @param truncated        der Server hat die Antwort am Token-Limit abgeschnitten
     * @param completionTokens erzeugte Token laut Server, {@code -1} ohne Angabe. Bei Modellen, die vor dem
     *                         Antworten „nachdenken“, zählt das Nachdenken mit – und gegen das Limit.
     * @param reasoningChars   Länge des mitgelieferten Nachdenkens in Zeichen (0, wenn der Server keines liefert)
     */
    record Reply(String toolArguments, String text, boolean truncated, String refusal, boolean contentFiltered,
                 long completionTokens, int reasoningChars) {
    }

    /** Der Server hat mit einem Fehlerstatus geantwortet. */
    static final class StatusException extends RuntimeException {
        private final int status;

        StatusException(int status, String message) {
            super(message);
            this.status = status;
        }

        int status() {
            return status;
        }
    }

    /** Der Server hat geantwortet, aber nicht mit JSON – meist stimmt dann die Adresse nicht. */
    static final class NotJsonException extends RuntimeException {
        NotJsonException(Throwable cause) {
            super("Antwort ist kein JSON", cause);
        }
    }

    /** Der Server war nicht erreichbar oder hat nicht rechtzeitig geantwortet. */
    static final class ConnectionException extends RuntimeException {
        private final boolean timeout;

        ConnectionException(String message, boolean timeout, Throwable cause) {
            super(message, cause);
            this.timeout = timeout;
        }

        boolean timeout() {
            return timeout;
        }
    }

    private static final ObjectMapper JSON = new ObjectMapper();
    /**
     * Höchstens so viel Antwort wird gelesen – ein fremder oder fehlerhafter Server soll nicht beliebig viel Speicher
     * belegen. Größer ist keine gültige Antwort (selbst eine lange Transkription hat nur wenige MB).
     */
    static final int MAX_BODY_BYTES = 32 * 1024 * 1024;
    /** Von einer Fehlerantwort genügt der Anfang (gezeigt werden ohnehin höchstens 300 Zeichen). */
    static final int MAX_ERROR_BYTES = 64 * 1024;

    // Weiterleitungen werden nicht verfolgt (Vorgabe von java.net.http) – der API-Schlüssel ginge sonst mit
    private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(15))
            .followRedirects(HttpClient.Redirect.NEVER).build();
    private final String baseUrl;
    private final String apiKey;
    private final int maxBodyBytes;

    OpenAiChatClient(String baseUrl, String apiKey) {
        this(baseUrl, apiKey, MAX_BODY_BYTES);
    }

    /** Mit eigener Obergrenze für die Antwort – für Tests. */
    OpenAiChatClient(String baseUrl, String apiKey, int maxBodyBytes) {
        this.baseUrl = baseUrl.replaceAll("/+$", "");
        this.apiKey = apiKey;
        this.maxBodyBytes = maxBodyBytes;
    }

    /** IDs der Modelle, die der Server anbietet. */
    List<String> listModels(Duration timeout) {
        JsonNode body = send(HttpRequest.newBuilder(URI.create(baseUrl + "/models")).GET(), timeout);
        List<String> ids = new ArrayList<>();
        JsonNode data = body.has("data") ? body.get("data") : body;
        if (data.isArray()) {
            data.forEach(model -> {
                if (model.hasNonNull("id")) {
                    ids.add(model.get("id").asText());
                }
            });
        }
        return ids;
    }

    /**
     * Stellt eine Anfrage mit genau einem Werkzeug, über das das Modell sein Ergebnis abliefern soll.
     *
     * @param tokenLimitField "max_completion_tokens" (OpenAI selbst verlangt das bei neueren Modellen) oder
     *                        "max_tokens" (alle übrigen Server)
     */
    Reply complete(String model, String system, List<Part> userParts, String toolName, String toolDescription,
                   Map<String, Object> toolSchema, long maxTokens, String tokenLimitField, Duration timeout) {
        ObjectNode request = multipartRequest(model, system, userParts, maxTokens, tokenLimitField);
        ObjectNode function = request.putArray("tools").addObject().put("type", "function").putObject("function");
        function.put("name", toolName);
        function.put("description", toolDescription);
        function.set("parameters", JSON.valueToTree(toolSchema));
        request.put("tool_choice", "auto");
        return replyOf(postCompletion(request, timeout), toolName);
    }

    /** Das Modell antwortet mit JSON nach dem Schema im Nachrichteninhalt. */
    Reply completeStructured(String model, String system, List<Part> userParts, String schemaName,
                             String schemaDescription, Map<String, Object> schema, long maxTokens,
                             String tokenLimitField, Duration timeout) {
        ObjectNode request = multipartRequest(model, system, userParts, maxTokens, tokenLimitField);
        ObjectNode format = request.putObject("response_format").put("type", "json_schema").putObject("json_schema");
        format.put("name", schemaName);
        format.put("description", schemaDescription);
        format.put("strict", true);
        format.set("schema", JSON.valueToTree(schema));
        return replyOf(postCompletion(request, timeout), null);
    }

    private static ObjectNode multipartRequest(String model, String system, List<Part> userParts, long maxTokens,
                                               String tokenLimitField) {
        ObjectNode request = JSON.createObjectNode();
        request.put("model", model);
        request.put(tokenLimitField, maxTokens);
        ArrayNode messages = request.putArray("messages");
        messages.addObject().put("role", "system").put("content", system);
        addUserMessage(messages, userParts);
        return request;
    }

    private JsonNode postCompletion(ObjectNode request, Duration timeout) {
        return send(HttpRequest.newBuilder(URI.create(baseUrl + "/chat/completions"))
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(request.toString(), StandardCharsets.UTF_8)), timeout);
    }

    private static Reply replyOf(JsonNode body, String toolName) {
        JsonNode choice = body.path("choices").path(0);
        JsonNode message = choice.path("message");
        String finishReason = choice.path("finish_reason").asText();
        return new Reply(
                toolName == null ? null : toolArgumentsOf(message, toolName),
                textOf(message.path("content")),
                "length".equals(finishReason),
                message.hasNonNull("refusal") ? message.get("refusal").asText() : null,
                "content_filter".equals(finishReason),
                body.path("usage").path("completion_tokens").asLong(-1),
                reasoningOf(message).length());
    }

    private static String toolArgumentsOf(JsonNode message, String toolName) {
        for (JsonNode call : message.path("tool_calls")) {
            JsonNode fn = call.path("function");
            if (toolName.equals(fn.path("name").asText()) && fn.hasNonNull("arguments")) {
                // laut Schnittstelle ein JSON-Text; manche Server liefern gleich das Objekt
                JsonNode arguments = fn.get("arguments");
                return arguments.isTextual() ? arguments.asText() : arguments.toString();
            }
        }
        return null;
    }

    /** Das Nachdenken heißt je nach Server "reasoning_content" (llama.cpp, vLLM, DeepSeek) oder "reasoning". */
    private static String reasoningOf(JsonNode message) {
        String reasoning = textOf(message.path("reasoning_content"));
        return reasoning.isEmpty() ? textOf(message.path("reasoning")) : reasoning;
    }

    /** Ein Beitrag eines Gesprächs: vom Anwender oder von der KI. */
    record Turn(boolean fromUser, String text) {
    }

    /** Ein Gespräch ohne Werkzeug: Das Modell antwortet mit Text auf den letzten Beitrag. */
    Reply chat(String model, String system, List<Turn> turns, long maxTokens, String tokenLimitField,
               Duration timeout) {
        ObjectNode request = JSON.createObjectNode();
        request.put("model", model);
        request.put(tokenLimitField, maxTokens);
        ArrayNode messages = request.putArray("messages");
        if (system != null && !system.isBlank()) {
            messages.addObject().put("role", "system").put("content", system);
        }
        for (Turn turn : turns) {
            messages.addObject().put("role", turn.fromUser() ? "user" : "assistant").put("content", turn.text());
        }
        return replyOf(postCompletion(request, timeout), null);
    }

    private static void addUserMessage(ArrayNode messages, List<Part> userParts) {
        ArrayNode content = messages.addObject().put("role", "user").putArray("content");
        for (Part part : userParts) {
            if (part.jpeg() != null) {
                content.addObject().put("type", "image_url").putObject("image_url")
                        .put("url", "data:image/jpeg;base64," + Base64.getEncoder().encodeToString(part.jpeg()));
            } else {
                content.addObject().put("type", "text").put("text", part.text());
            }
        }
    }

    /** "content" ist meist ein Text, bei manchen Servern eine Liste von Textbausteinen. */
    private static String textOf(JsonNode content) {
        if (content.isTextual()) {
            return content.asText();
        }
        StringBuilder text = new StringBuilder();
        if (content.isArray()) {
            content.forEach(part -> text.append(part.path("text").asText("")));
        }
        return text.toString();
    }

    private JsonNode send(HttpRequest.Builder builder, Duration timeout) {
        builder.timeout(timeout).header("Accept", "application/json");
        if (apiKey != null && !apiKey.isBlank()) {
            builder.header("Authorization", "Bearer " + apiKey);
        }
        CompletableFuture<HttpResponse<ReceivedBody>> pending = http.sendAsync(builder.build(), info ->
                new BoundedBodySubscriber(info.statusCode() >= 300 ? MAX_ERROR_BYTES : maxBodyBytes));
        HttpResponse<ReceivedBody> response;
        try {
            // Die Zeitgrenze umfasst auch den Antwortkörper, nachdem die HTTP-Header angekommen sind.
            response = pending.get(timeout.toNanos(), TimeUnit.NANOSECONDS);
        } catch (TimeoutException e) {
            pending.cancel(true);
            throw new ConnectionException("Zeitüberschreitung", true, e);
        } catch (ExecutionException e) {
            Throwable cause = e.getCause();
            if (cause instanceof HttpTimeoutException) {
                throw new ConnectionException("Zeitüberschreitung", true, cause);
            }
            String message = cause.getMessage() != null ? cause.getMessage() : cause.getClass().getSimpleName();
            throw new ConnectionException(message, false, cause);
        } catch (InterruptedException e) {
            pending.cancel(true);
            Thread.currentThread().interrupt();
            throw new ConnectionException("unterbrochen", false, e);
        }
        int status = response.statusCode();
        ReceivedBody body = response.body();
        if (status >= 300 && status < 400) {
            throw new StatusException(status, "redirect not followed (HTTP " + status + ")");
        }
        if (status >= 400) {
            throw new StatusException(status, errorMessage(new String(body.bytes(), StandardCharsets.UTF_8)));
        }
        if (body.tooLarge()) {
            // wie eine unbrauchbare Antwort – ohne sie ganz einzulesen
            throw new NotJsonException(new IOException("Antwort größer als " + (maxBodyBytes >> 20) + " MB"));
        }
        try {
            return JSON.readTree(body.bytes());
        } catch (IOException e) {
            throw new NotJsonException(e);
        }
    }

    private record ReceivedBody(byte[] bytes, boolean tooLarge) {
    }

    /** Liest höchstens das passende Limit für den Status und beendet dann den Empfang. */
    private static final class BoundedBodySubscriber implements HttpResponse.BodySubscriber<ReceivedBody> {
        private final CompletableFuture<ReceivedBody> result = new CompletableFuture<>();
        private final ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        private final byte[] buffer = new byte[8192];
        private final int limit;
        private Flow.Subscription subscription;

        BoundedBodySubscriber(int limit) {
            this.limit = limit;
        }

        @Override
        public CompletableFuture<ReceivedBody> getBody() {
            return result;
        }

        @Override
        public void onSubscribe(Flow.Subscription subscription) {
            this.subscription = subscription;
            subscription.request(1);
        }

        @Override
        public void onNext(List<ByteBuffer> buffers) {
            for (ByteBuffer source : buffers) {
                while (source.hasRemaining()) {
                    int count = Math.min(source.remaining(), Math.min(buffer.length, limit - bytes.size()));
                    if (count == 0) {
                        result.complete(new ReceivedBody(bytes.toByteArray(), true));
                        subscription.cancel();
                        return;
                    }
                    source.get(buffer, 0, count);
                    bytes.write(buffer, 0, count);
                }
            }
            subscription.request(1);
        }

        @Override
        public void onError(Throwable error) {
            result.completeExceptionally(error);
        }

        @Override
        public void onComplete() {
            result.complete(new ReceivedBody(bytes.toByteArray(), false));
        }
    }

    /** {"error": {"message": "…"}} oder {"error": "…"} – sonst der Anfang des Rohtexts. */
    private static String errorMessage(String body) {
        try {
            JsonNode error = JSON.readTree(body).path("error");
            if (error.isTextual()) {
                return error.asText();
            }
            if (error.hasNonNull("message")) {
                return error.get("message").asText();
            }
        } catch (IOException ignored) {
            // kein JSON
        }
        String text = body == null ? "" : body.strip();
        return text.length() > 300 ? text.substring(0, 300) + "…" : text;
    }
}
