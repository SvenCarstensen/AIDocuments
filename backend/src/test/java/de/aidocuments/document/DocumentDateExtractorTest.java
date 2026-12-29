package de.aidocuments.document;

import static org.assertj.core.api.Assertions.assertThat;

import java.time.LocalDate;
import org.junit.jupiter.api.Test;

class DocumentDateExtractorTest {

    @Test
    void extractsShortYearFromTheInvoiceDateLabel() {
        String text = """
                Auftragsdatum: 02.03.24
                Nummer: 123 Rechnungsdatum : 17.03.24
                Leistungsdatum: 04.03.24
                Zahlbar bis: 31.03.24
                """;

        assertThat(DocumentDateExtractor.extract(text)).isEqualTo(LocalDate.of(2024, 3, 17));
    }

    @Test
    void acceptsRepeatedLabelsWithTheSameDate() {
        assertThat(DocumentDateExtractor.extract("""
                Rechnungsdatum: 17.03.2024
                Ausstellungsdatum: 2024-03-17
                """)).isEqualTo(LocalDate.of(2024, 3, 17));
    }

    @Test
    void readsSlashDatesUnderGermanLabels() {
        assertThat(DocumentDateExtractor.extract("Rechnungsdatum: 03/04/2024"))
                .isEqualTo(LocalDate.of(2024, 4, 3));
        assertThat(DocumentDateExtractor.extract("Rechnungsdatum: 31/04/2024")).isNull();
    }

    @Test
    void readsGermanSlashDatesWithASpaceInTheOcrYear() {
        assertThat(DocumentDateExtractor.extract("Rechnungsdatum: 14/08/20 19"))
                .isEqualTo(LocalDate.of(2019, 8, 14));
        assertThat(DocumentDateExtractor.extract("Rechnungsdatum: 14/08/20\u00a019"))
                .isEqualTo(LocalDate.of(2019, 8, 14));
        assertThat(DocumentDateExtractor.extract("Rechnungsdatum: 14/08/20  19")).isNull();
    }

    @Test
    void leavesAmbiguousEnglishSlashDatesUnread() {
        assertThat(DocumentDateExtractor.extract("Invoice date: 03/04/2024")).isNull();
    }

    @Test
    void ignoresDatesFromOtherFieldsAndUnlabelledDates() {
        assertThat(DocumentDateExtractor.extract("""
                17.03.2024
                Auftragsdatum: 02.03.2024
                Leistungsdatum: 04.03.2024
                Lieferdatum: 06.03.2024
                Fälligkeitsdatum: 31.03.2024
                """)).isNull();
    }

    @Test
    void rejectsConflictingOrInvalidDocumentDates() {
        assertThat(DocumentDateExtractor.extract("""
                Rechnungsdatum: 17.03.2024
                Belegdatum: 18.03.2024
                """)).isNull();
        assertThat(DocumentDateExtractor.extract("Rechnungsdatum: 31.04.2024")).isNull();
    }
}
