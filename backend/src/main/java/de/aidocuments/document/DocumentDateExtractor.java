package de.aidocuments.document;

import de.aidocuments.ai.DocumentAnalysis;
import java.time.LocalDate;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Erkennt ein ausdrücklich beschriftetes Ausstellungsdatum im Dokumenttext. */
final class DocumentDateExtractor {

    private static final Pattern GERMAN_LABEL = Pattern.compile("Rechnungsdatum|Ausstellungsdatum|Belegdatum",
            Pattern.CASE_INSENSITIVE);
    private static final Pattern INVOICE_LABEL = Pattern.compile("Rechnungsdatum|Invoice\\h+date",
            Pattern.CASE_INSENSITIVE);
    private static final Pattern SPLIT_SLASH_YEAR = Pattern.compile("(?<=/\\d{2})\\h(?=\\d{2}$)");
    private static final String LABEL = GERMAN_LABEL.pattern() + "|Invoice\\h+date|Issue\\h+date";
    private static final Pattern LABELLED_DATE = Pattern.compile(
            "(?:^\\h*(?<lineLabel>" + LABEL + ")\\h+"
                    + "|(?<![\\p{L}\\p{M}\\p{N}-])(?<colonLabel>" + LABEL + ")\\h*:\\h*(?:\\R\\h*)?)"
                    + "(?<date>\\d{4}-\\d{2}-\\d{2}|\\d{1,2}\\.\\d{1,2}\\.(?:\\d{4}|\\d{2})"
                    + "|\\d{1,2}/\\d{1,2}/\\d{2}\\h?\\d{2})\\h*$",
            Pattern.CASE_INSENSITIVE | Pattern.MULTILINE);

    record Evidence(LocalDate date, boolean conflicting, boolean rejectedInvoiceDate) {
    }

    private DocumentDateExtractor() {
    }

    static LocalDate extract(String... texts) {
        return find(null, false, texts).date();
    }

    static Evidence find(LocalDate latestInvoiceDate, boolean invoice, String... texts) {
        LocalDate date = null;
        boolean conflicting = false;
        boolean rejectedInvoiceDate = false;
        for (String text : texts) {
            if (text == null) {
                continue;
            }
            Matcher field = LABELLED_DATE.matcher(text);
            while (field.find()) {
                String label = field.group("lineLabel");
                if (label == null) {
                    label = field.group("colonLabel");
                }
                String value = field.group("date");
                if (value.indexOf('/') >= 0) {
                    if (!GERMAN_LABEL.matcher(label).matches()) {
                        continue;
                    }
                    value = SPLIT_SLASH_YEAR.matcher(value).replaceFirst("").replace('/', '.');
                }
                LocalDate candidate = DocumentAnalysis.parseDate(value);
                if (candidate == null) {
                    continue;
                }
                if (latestInvoiceDate != null && candidate.isAfter(latestInvoiceDate)
                        && (invoice || INVOICE_LABEL.matcher(label).matches())) {
                    rejectedInvoiceDate = true;
                    continue;
                }
                if (date != null && !date.equals(candidate)) {
                    conflicting = true;
                }
                date = candidate;
            }
        }
        return new Evidence(conflicting ? null : date, conflicting, rejectedInvoiceDate);
    }
}
