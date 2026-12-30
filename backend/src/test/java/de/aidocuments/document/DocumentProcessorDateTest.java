package de.aidocuments.document;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import de.aidocuments.ai.AiAnalysisService;
import de.aidocuments.ai.AiException;
import de.aidocuments.ai.BuiltinOcrService;
import de.aidocuments.ai.DocumentAnalysis;
import de.aidocuments.einvoice.EInvoice;
import de.aidocuments.i18n.Messages;
import de.aidocuments.i18n.Msg;
import de.aidocuments.search.SearchIndex;
import de.aidocuments.settings.AiSettingsService;
import java.nio.file.Path;
import java.time.LocalDate;
import java.util.List;
import java.util.Optional;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor;

class DocumentProcessorDateTest {

    private static final Path PDF = Path.of("probe.pdf");
    private static final String WRONG_INVOICE_DATE = "2094-03-17";
    private static final String WRONG_PDF_TEXT = """
            Rechnungsdatum: 17/03/2094
            Für die erbrachten Leistungen stellen wir Ihnen den folgenden Betrag in Rechnung.
            """;
    private final Document doc = new Document("probe", "probe.pdf", "probe.pdf", "abc", 10, DocumentSource.UPLOAD);
    private final DocumentRepository documents = mock(DocumentRepository.class);
    private final AiAnalysisService ai = mock(AiAnalysisService.class);
    private final BuiltinOcrService ocr = mock(BuiltinOcrService.class);
    private final PdfExtractor pdfExtractor = mock(PdfExtractor.class);
    private LocalDate savedDate;
    private DocumentProcessor processor;

    @BeforeEach
    void setUp() throws Exception {
        when(documents.findById(doc.getId())).thenReturn(Optional.of(doc));
        when(documents.save(doc)).thenAnswer(call -> {
            savedDate = doc.getDocumentDate();
            return doc;
        });
        doAnswer(call -> documents.save(doc)).when(documents).saveAnalysis(any(), any());
        FileStorage storage = mock(FileStorage.class);
        when(storage.resolve(doc.getStoragePath())).thenReturn(PDF);
        when(pdfExtractor.extract(any(), any())).thenReturn(new PdfExtractor.PdfContent(1, """
                Auftragsdatum: 02.03.24
                Für die erbrachten Leistungen stellen wir Ihnen den folgenden Betrag in Rechnung.
                """, false, null));
        when(ai.isEnabled()).thenReturn(true);
        when(ai.analyze(any())).thenReturn(analysisWithDate(""));
        when(ocr.isAvailable()).thenReturn(true);
        ThreadPoolTaskExecutor aiExecutor = mock(ThreadPoolTaskExecutor.class);
        doAnswer(call -> {
            call.<Runnable>getArgument(0).run();
            return null;
        }).when(aiExecutor).execute(any(Runnable.class));
        AiSettingsService aiSettings = mock(AiSettingsService.class);
        when(aiSettings.current()).thenReturn(mock(AiSettingsService.Effective.class));
        processor = new DocumentProcessor(documents, mock(DocumentTextRepository.class), storage, pdfExtractor,
                ai, ocr, mock(DocumentFacets.class), mock(SearchIndex.class), mock(ThreadPoolTaskExecutor.class),
                aiExecutor, aiSettings, mock(DuplicateDetector.class), mock(Messages.class));
    }

    @Test
    void readsAndSavesTheInvoiceDateFromTheFirstPageHeader() throws Exception {
        when(ocr.transcribeFirstPageHeader(PDF)).thenReturn("""
                Rechnungsdatum: 17.03.24
                Leistungsdatum: 04.03.24
                """);

        processor.process(doc.getId());

        verify(ocr).transcribeFirstPageHeader(PDF);
        assertThat(savedDate).isEqualTo(LocalDate.of(2024, 3, 17));
        assertThat(doc.getStatus()).isEqualTo(DocumentStatus.INDEXED);
    }

    @Test
    void preservesAnExistingDocumentDateWhenTheAnalysisReturnsNone() throws Exception {
        LocalDate existing = LocalDate.of(2024, 3, 15);
        doc.setDocumentDate(existing);

        processor.process(doc.getId());

        verify(ocr, never()).transcribeFirstPageHeader(any());
        assertThat(savedDate).isEqualTo(existing);
    }

    @Test
    void savesAValidDateFromTheNewAnalysisWithoutHeaderOcr() throws Exception {
        doc.setDocumentDate(LocalDate.of(2024, 3, 15));
        when(ai.analyze(any())).thenReturn(analysisWithDate("2024-03-17"));

        processor.process(doc.getId());

        verify(ocr, never()).transcribeFirstPageHeader(any());
        assertThat(savedDate).isEqualTo(LocalDate.of(2024, 3, 17));
    }

    @Test
    void acceptsADateInTheNearFuture() throws Exception {
        LocalDate upcoming = LocalDate.now().plusDays(7);
        when(ai.analyze(any())).thenReturn(analysisWithDate(upcoming.toString()));

        processor.process(doc.getId());

        assertThat(savedDate).isEqualTo(upcoming);
    }

    @Test
    void recoversTheInvoiceDateFromHeaderOcrWhenAiAndPdfTextRepeatTheWrongYear() throws Exception {
        when(pdfExtractor.extract(any(), any())).thenReturn(new PdfExtractor.PdfContent(1, WRONG_PDF_TEXT, false, null));
        when(ai.analyze(any())).thenReturn(analysisWithDate(WRONG_INVOICE_DATE));
        when(ocr.transcribeFirstPageHeader(PDF)).thenReturn("""
                Rechnungsdatum: 17/03/20 24
                Leistungsdatum: 04/03/2024
                """);

        processor.process(doc.getId());

        verify(ocr).transcribeFirstPageHeader(PDF);
        assertThat(savedDate).isEqualTo(LocalDate.of(2024, 3, 17));
        assertThat(doc.getStatus()).isEqualTo(DocumentStatus.INDEXED);
    }

    @Test
    void recoversTheInvoiceDateFromPartialPdfTextWhenAiTranscriptionHasTheWrongYear() throws Exception {
        when(pdfExtractor.extract(any(), any())).thenReturn(new PdfExtractor.PdfContent(1,
                "Rechnungsdatum: 17/03/2024", false, null));
        when(ai.analyze(any())).thenReturn(analysisWithDate(WRONG_INVOICE_DATE, WRONG_PDF_TEXT));

        processor.process(doc.getId());

        assertThat(savedDate).isEqualTo(LocalDate.of(2024, 3, 17));
    }

    @Test
    void leavesTheDateEmptyWhenTheHeaderOnlyContainsOtherDates() throws Exception {
        when(pdfExtractor.extract(any(), any())).thenReturn(new PdfExtractor.PdfContent(1, WRONG_PDF_TEXT, false, null));
        when(ai.analyze(any())).thenReturn(analysisWithDate(WRONG_INVOICE_DATE));
        when(ocr.transcribeFirstPageHeader(PDF)).thenReturn("""
                Leistungsdatum: 04/03/2024
                Fälligkeitsdatum: 31/03/2024
                """);

        processor.process(doc.getId());

        assertThat(savedDate).isNull();
        assertThat(doc.getStatus()).isEqualTo(DocumentStatus.INDEXED);
    }

    @Test
    void leavesTheDateEmptyWhenTheHeaderContainsConflictingIssueDates() throws Exception {
        when(ai.analyze(any())).thenReturn(analysisWithDate(WRONG_INVOICE_DATE));
        when(ocr.transcribeFirstPageHeader(PDF)).thenReturn("""
                Rechnungsdatum: 17/03/2024
                Ausstellungsdatum: 18/03/2024
                """);

        processor.process(doc.getId());

        assertThat(savedDate).isNull();
    }

    @Test
    void leavesTheDateEmptyWhenOnlyThePdfTextSuggestsADistantFutureDate() throws Exception {
        when(ai.isEnabled()).thenReturn(false);
        when(pdfExtractor.extract(any(), any())).thenReturn(new PdfExtractor.PdfContent(1, """
                Rechnungsdatum: 17.03.2094
                Für die erbrachten Leistungen stellen wir Ihnen den folgenden Betrag in Rechnung.
                """, false, null));

        processor.process(doc.getId());

        assertThat(savedDate).isNull();
        assertThat(doc.getStatus()).isEqualTo(DocumentStatus.TEXT_ONLY);
    }

    @Test
    void preservesAnExistingDateWhenTheAnalysisReturnsADistantFutureDate() throws Exception {
        LocalDate existing = LocalDate.of(2024, 3, 15);
        doc.setDocumentDate(existing);
        when(ai.analyze(any())).thenReturn(analysisWithDate(WRONG_INVOICE_DATE));

        processor.process(doc.getId());

        assertThat(savedDate).isEqualTo(existing);
    }

    @Test
    void usesTheStructuredInvoiceDateWhenTheAnalysisReturnsADistantFutureDate() throws Exception {
        LocalDate issueDate = LocalDate.of(2024, 3, 15);
        EInvoice invoice = mock(EInvoice.class);
        when(invoice.issueDate()).thenReturn(issueDate);
        when(pdfExtractor.extract(any(), any())).thenReturn(new PdfExtractor.PdfContent(1, WRONG_PDF_TEXT, false,
                invoice));
        when(ai.analyze(any())).thenReturn(analysisWithDate(WRONG_INVOICE_DATE));

        processor.process(doc.getId());

        assertThat(savedDate).isEqualTo(issueDate);
    }

    @Test
    void keepsTheAnalysisWhenHeaderOcrFails() throws Exception {
        when(ocr.transcribeFirstPageHeader(PDF)).thenThrow(new AiException(Msg.of("ai.error.timeout")));

        processor.process(doc.getId());

        verify(ocr).transcribeFirstPageHeader(PDF);
        assertThat(savedDate).isNull();
        assertThat(doc.getStatus()).isEqualTo(DocumentStatus.INDEXED);
        assertThat(doc.getTitle()).isEqualTo("Rechnung");
    }

    @Test
    void savesAppointmentsOnlyWhenAnalysisSucceeds() throws Exception {
        var event = new DocumentAnalysis.Appointment("Wartung", "2030-01-02", "09:30", "Werk");
        var analysis = new DocumentAnalysis("Wartung", "Besuch", "Brief", "", "2025-03-17", "de",
                List.of("wartung"), List.of(), List.of(event, event), "");
        when(ai.analyze(any())).thenReturn(new AiAnalysisService.Result(analysis, false, List.of()))
                .thenThrow(new AiException(Msg.of("ai.error.timeout")));

        processor.process(doc.getId());
        verify(documents).saveAnalysis(doc, List.of(event));
        processor.process(doc.getId());
        assertThat(doc.getStatus()).isEqualTo(DocumentStatus.FAILED);
        verify(documents).saveAnalysis(any(), any());
    }

    private static AiAnalysisService.Result analysisWithDate(String date) {
        return analysisWithDate(date, "");
    }

    private static AiAnalysisService.Result analysisWithDate(String date, String fullText) {
        var analysis = new DocumentAnalysis("Rechnung", "Wartung", "Rechnung", "Beispielwerk", date, "de",
                List.of(), List.of(), List.of(), fullText);
        return new AiAnalysisService.Result(analysis, !fullText.isBlank(), List.of());
    }
}
