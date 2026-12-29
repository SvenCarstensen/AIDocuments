package de.aidocuments.ai;

import com.fasterxml.jackson.annotation.JsonPropertyDescription;
import java.time.LocalDate;
import java.time.Year;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeFormatterBuilder;
import java.time.format.DateTimeParseException;
import java.time.format.ResolverStyle;
import java.time.temporal.ChronoField;
import java.util.List;

/**
 * Strukturierte Antwort der KI. Aus dieser Klasse leitet das SDK das JSON-Schema ab;
 * die Beschreibungen sind Teil des Prompts.
 */
public record DocumentAnalysis(

        @JsonPropertyDescription("Kurzer, aussagekräftiger Titel, an dem man das Dokument in einer Liste sofort "
                + "erkennt, z. B. 'Stromrechnung März 2025' oder 'Mietvertrag Musterstraße 12'. Ohne Dateiendung.")
        String title,

        @JsonPropertyDescription("Zusammenfassung in zwei bis vier Sätzen: Worum geht es, was ist das Wesentliche, "
                + "was muss der Empfänger ggf. tun und bis wann?")
        String summary,

        @JsonPropertyDescription("Genau eine Dokumentart aus der in der Aufgabe genannten Liste.")
        String category,

        @JsonPropertyDescription("Aussteller bzw. Absender des Dokuments (Firma, Behörde oder Person), in der "
                + "gebräuchlichen Kurzform ohne Anschrift. Leerer String, wenn nicht erkennbar.")
        String correspondent,

        @JsonPropertyDescription(DocumentAnalysis.DATE_DESCRIPTION)
        String documentDate,

        @JsonPropertyDescription("Sprache des Dokuments als ISO-639-1-Code, z. B. 'de' oder 'en'.")
        String language,

        @JsonPropertyDescription("Drei bis sechs Schlagworte in Kleinbuchstaben, unter denen jemand das Dokument "
                + "später suchen würde. Themen, keine Wiederholung von Dokumentart oder Absender.")
        List<String> tags,

        @JsonPropertyDescription("Die wichtigsten konkreten Angaben des Dokuments als Bezeichnung-Wert-Paare, "
                + "z. B. Rechnungsnummer, Betrag, Fälligkeit, Kundennummer, Vertragslaufzeit, Aktenzeichen, IBAN. "
                + "Fristen und Termine (Zahlungsziel, Kündigungsfrist, Abgabe- oder Widerspruchsfrist) mit ihrem "
                + "Datum. Höchstens zehn; leere Liste, wenn es keine gibt.")
        List<Fact> keyFacts,

        @JsonPropertyDescription("Nur befüllen, wenn die Aufgabe eine Transkription verlangt: der vollständige "
                + "Text des Dokuments in Lesereihenfolge, Seiten durch eine Leerzeile getrennt. Sonst leerer String.")
        String fullText) {

    static final String DATE_DESCRIPTION = "Ausstellungs- oder Briefdatum, bei Rechnungen das Rechnungsdatum. "
            + "Leistungs-, Auftrags- und Fälligkeitsdaten sind separate Angaben. "
            + "Format JJJJ-MM-TT. Leerer String, wenn das Ausstellungsdatum fehlt oder unlesbar ist.";

    private static final DateTimeFormatter GERMAN_DATE = DateTimeFormatter.ofPattern("d.M.uuuu")
            .withResolverStyle(ResolverStyle.STRICT);
    private static final DateTimeFormatter SHORT_GERMAN_DATE = new DateTimeFormatterBuilder()
            .appendPattern("d.M.")
            .appendValueReduced(ChronoField.YEAR, 2, 2, 1970)
            .toFormatter()
            .withResolverStyle(ResolverStyle.STRICT);

    /** Liest ein Belegdatum als JJJJ-MM-TT, TT.MM.JJJJ oder TT.MM.JJ. */
    public static LocalDate parseDate(String value) {
        if (value == null || value.isBlank()) {
            return null;
        }
        String text = value.strip();
        int yearStart = text.lastIndexOf('.') + 1;
        try {
            if (yearStart == 0) {
                return LocalDate.parse(text);
            }
            if (text.length() - yearStart != 2) {
                return LocalDate.parse(text, GERMAN_DATE);
            }
            LocalDate date = LocalDate.parse(text, SHORT_GERMAN_DATE);
            // Zweistellige Jahre gehören ins feste Fenster 1970–2069 und höchstens ins laufende Jahr.
            return date.getYear() <= Year.now().getValue() ? date : null;
        } catch (DateTimeParseException invalid) {
            return null;
        }
    }

    public record Fact(
            @JsonPropertyDescription("Bezeichnung, z. B. 'Rechnungsbetrag'") String label,
            @JsonPropertyDescription("Wert so, wie er im Dokument steht, z. B. '119,00 €'") String value) {
    }
}
