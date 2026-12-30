package de.aidocuments.ai;

import static org.assertj.core.api.Assertions.assertThat;

import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;

/** Lokale Modelle halten das Ergebnis-Schema nicht immer ein – diese Abweichungen müssen lesbar bleiben. */
class LenientAnalysisParserTest {

    @Test
    void readsAWellFormedResult() {
        DocumentAnalysis analysis = LenientAnalysisParser.parse(Map.of(
                "title", "Stromrechnung 2024",
                "tags", List.of("strom", "energie"),
                "keyFacts", List.of(Map.of("label", "Betrag", "value", "482,17 EUR"))));

        assertThat(analysis.title()).isEqualTo("Stromrechnung 2024");
        assertThat(analysis.tags()).containsExactly("strom", "energie");
        assertThat(analysis.keyFacts()).containsExactly(new DocumentAnalysis.Fact("Betrag", "482,17 EUR"));
        assertThat(analysis.summary()).isEmpty();
        assertThat(analysis.fullText()).isEmpty();
    }

    @Test
    void acceptsListsThatArriveAsText() {
        DocumentAnalysis analysis = LenientAnalysisParser.parse(Map.of(
                "tags", "strom, energie; nachzahlung",
                "keyFacts", "[{\"label\":\"Rechnungsnummer\",\"value\":\"4711\"}]"));

        assertThat(analysis.tags()).containsExactly("strom", "energie", "nachzahlung");
        assertThat(analysis.keyFacts()).containsExactly(new DocumentAnalysis.Fact("Rechnungsnummer", "4711"));
    }

    @Test
    void keepsDistinctAppointmentsWithValidDatesAndTimes() {
        var result = LenientAnalysisParser.parse(Map.of("appointments", """
                [{"title":" Besuch ","date":"2032-02-29","time":"09:30","location":" Halle A "},
                 {"title":"Besuch","date":"2032-02-29","time":"09:30","location":"Halle A"},
                 {"title":"Besuch","date":"2032-02-29","time":"15:00","location":"Halle A"},
                 {"title":"Abgabe","date":"2032-02-29"},
                 {"title":"X","date":"2031-02-29"}, {"title":"X","date":"2032-01-02","time":"24:00"},
                 {"title":"X","date":"2032-01-02","time":"9:00"}, {"title":"X","date":"0000-01-01"},
                 {"title":" ","date":"2032-02-29"}, {"title":{},"date":"2032-02-29"}, null]
                """));
        assertThat(result.appointments()).containsExactly(
                new DocumentAnalysis.Appointment("Besuch", "2032-02-29", "09:30", "Halle A"),
                new DocumentAnalysis.Appointment("Besuch", "2032-02-29", "15:00", "Halle A"),
                new DocumentAnalysis.Appointment("Abgabe", "2032-02-29", "", ""));
    }

    @Test
    void onlyAnExplicitEmptyArrayClearsTheCalendar() throws Exception {
        assertThat(LenientAnalysisParser.parse(Map.of()).appointments()).isNull();
        assertThat(LenientAnalysisParser.parse(Map.of("appointments", List.of(42))).appointments()).isNull();
        assertThat(LenientAnalysisParser.parse(Map.of("appointments", List.of())).appointments()).isEmpty();
        String prefix = "{\"appointments\":[{\"title\":\"Besuch\",\"date\":\"2028-01-03\"";
        assertThat(LenientAnalysisParser.parseTruncated(prefix + "},{\"title\":\"Abg").appointments()).isNull();
        assertThat(LenientAnalysisParser.parseTruncated(prefix + "}],\"fullText\":\"Tex").appointments())
                .containsExactly(new DocumentAnalysis.Appointment("Besuch", "2028-01-03", "", ""));
    }

    @Test
    void limitsAppointmentCountAndTextWithoutSplittingCharacters() {
        var events = java.util.stream.IntStream.range(0, 60).mapToObj(i ->
                Map.of("title", "Termin " + i, "date", "2030-01-01", "location", "a".repeat(199) + "📍b")).toList();
        assertThat(LenientAnalysisParser.parse(Map.of("appointments", events)).appointments()).hasSize(50)
                .allSatisfy(event -> assertThat(event.location()).isEqualTo("a".repeat(199) + "📍"));
    }

    @Test
    void acceptsKeyFactsInOtherShapes() {
        assertThat(LenientAnalysisParser.parse(Map.of("keyFacts", "Betrag: 12,00 EUR\nFällig: 14.03.2025")).keyFacts())
                .containsExactly(new DocumentAnalysis.Fact("Betrag", "12,00 EUR"),
                        new DocumentAnalysis.Fact("Fällig", "14.03.2025"));
        assertThat(LenientAnalysisParser.parse(Map.of("keyFacts", Map.of("IBAN", "DE12 3456"))).keyFacts())
                .containsExactly(new DocumentAnalysis.Fact("IBAN", "DE12 3456"));
        assertThat(LenientAnalysisParser.parse(Map.of("keyFacts", List.of(Map.of("Kundennummer", 88123)))).keyFacts())
                .containsExactly(new DocumentAnalysis.Fact("Kundennummer", "88123"));
        assertThat(LenientAnalysisParser.parse(Map.of("keyFacts", "keine")).keyFacts()).isEmpty();
    }

    @Test
    void findsTheJsonObjectInsideSurroundingText() throws Exception {
        DocumentAnalysis analysis = LenientAnalysisParser.parseText(
                "Hier ist das Ergebnis:\n```json\n{\"title\": \"Mietvertrag\", \"tags\": [\"miete\"], \"pages\": 3}\n```");

        assertThat(analysis.title()).isEqualTo("Mietvertrag");
        assertThat(analysis.tags()).containsExactly("miete");
    }

    @Test
    void namesWhatMakesAResultUnusable() {
        DocumentAnalysis complete = new DocumentAnalysis("Stromrechnung 2024", "Nachzahlung von 482,17 EUR.",
                "Rechnung", "Stadtwerke", "2025-02-28", "de", List.of("strom"), List.of(), List.of(), "");
        assertThat(AiAnalysisService.problemsOf(complete, false)).isEmpty();
        assertThat(AiAnalysisService.problemsOf(complete, true)).singleElement().asString().contains("fullText");

        DocumentAnalysis sloppy = new DocumentAnalysis("", "", "Stromrechnung", "", "Ende Februar", "de",
                List.of(), List.of(), List.of(), "");
        assertThat(AiAnalysisService.problemsOf(sloppy, false)).hasSize(5)
                .anySatisfy(problem -> assertThat(problem).contains("category").contains("Stromrechnung"))
                .anySatisfy(problem -> assertThat(problem).contains("documentDate").contains("JJJJ-MM-TT"));
    }

    @Test
    void readsDatesInIsoAndGermanNotation() {
        assertThat(DocumentAnalysis.parseDate("2025-03-14")).hasToString("2025-03-14");
        assertThat(DocumentAnalysis.parseDate(" 14.03.2025 ")).hasToString("2025-03-14");
        assertThat(DocumentAnalysis.parseDate("3.1.2025")).hasToString("2025-01-03");
        assertThat(DocumentAnalysis.parseDate("14.03.25")).hasToString("2025-03-14");
        assertThat(DocumentAnalysis.parseDate("31.04.2025")).isNull();
        assertThat(DocumentAnalysis.parseDate("29.02.25")).isNull();
        assertThat(DocumentAnalysis.parseDate("März 2025")).isNull();
        assertThat(DocumentAnalysis.parseDate("")).isNull();
    }

    /** Für die Claude API leitet das SDK das Antwortschema aus der Klasse ab – das muss ohne Netz gelingen. */
    @Test
    void structuredOutputSchemaCanBeDerivedFromTheResultClass() {
        var params = com.anthropic.models.beta.messages.MessageCreateParams.builder()
                .model("claude-opus-5-5")
                .maxTokens(1000L)
                .addUserMessage("Erschließe das Dokument.")
                .outputConfig(DocumentAnalysis.class)
                .build();

        assertThat(params.rawParams()._body().toString()).contains("keyFacts", "documentDate", "appointments");
    }

    @Test
    void closesJsonThatWasCutOffBehindTheLastCompleteValue() {
        // mitten in einem Textwert: der angefangene Wert entfällt
        assertThat(LenientAnalysisParser.closeTruncated("{\"title\":\"A\",\"summary\":\"Der Abs"))
                .isEqualTo("{\"title\":\"A\"}");
        // nach einem Schlüssel, in einer Liste, in einem verschachtelten Objekt
        assertThat(LenientAnalysisParser.closeTruncated("{\"title\":\"A\",\"summary\":")).isEqualTo("{\"title\":\"A\"}");
        assertThat(LenientAnalysisParser.closeTruncated("{\"tags\":[\"a\",\"b")).isEqualTo("{\"tags\":[\"a\"]}");
        assertThat(LenientAnalysisParser.closeTruncated("{\"keyFacts\":[{\"label\":\"x\",\"value\":\"1\"},{\"label\":\"y"))
                .isEqualTo("{\"keyFacts\":[{\"label\":\"x\",\"value\":\"1\"},{}]}");
        // Anführungszeichen und Klammern in Texten zählen nicht mit; eine angefangene Zahl entfällt
        assertThat(LenientAnalysisParser.closeTruncated("{\"a\":\"x \\\" } ]\",\"n\":12")).isEqualTo("{\"a\":\"x \\\" } ]\"}");
        // Vollständiges bleibt, wie es ist – samt Text davor und danach
        assertThat(LenientAnalysisParser.closeTruncated("Hier: {\"a\":[1,2]} Ende")).isEqualTo("{\"a\":[1,2]}");
        assertThat(LenientAnalysisParser.closeTruncated("kein JSON")).isNull();
    }

    @Test
    void readsACutOffAnswerUpToTheBreak() throws Exception {
        DocumentAnalysis analysis = LenientAnalysisParser.parseTruncated(
                "{\"title\":\"Stromrechnung\",\"tags\":[\"strom\"],\"keyFacts\":[{\"label\":\"Betrag\",\"value\":\"48");

        assertThat(analysis.title()).isEqualTo("Stromrechnung");
        assertThat(analysis.tags()).containsExactly("strom");
        assertThat(analysis.keyFacts()).isEmpty();
    }
}
