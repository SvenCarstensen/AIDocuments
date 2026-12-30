package de.aidocuments.document;

import de.aidocuments.ai.AiAnalysisService;
import de.aidocuments.ai.AiException;
import de.aidocuments.ai.BuiltinOcrService;
import de.aidocuments.ai.DocumentAnalysis;
import de.aidocuments.document.PdfExtractor.PdfContent;
import de.aidocuments.document.PdfExtractor.PdfReadException;
import de.aidocuments.i18n.Messages;
import de.aidocuments.i18n.Msg;
import de.aidocuments.i18n.MsgCodec;
import de.aidocuments.search.SearchIndex;
import de.aidocuments.settings.AiSettingsService;
import java.time.Instant;
import java.time.LocalDate;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.Set;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor;
import org.springframework.stereotype.Component;

/**
 * Die Verarbeitungs-Pipeline eines Dokuments: PDF lesen → Vorschaubild → KI-Analyse → speichern → indizieren.
 * Läuft im Hintergrund; der Fortschritt ist am Status des Dokuments ablesbar.
 */
@Component
public class DocumentProcessor {

    private static final Logger log = LoggerFactory.getLogger(DocumentProcessor.class);

    private final DocumentRepository documents;
    private final DocumentTextRepository texts;
    private final FileStorage storage;
    private final PdfExtractor pdfExtractor;
    private final AiAnalysisService ai;
    private final BuiltinOcrService builtinOcr;
    private final DocumentFacets facets;
    private final SearchIndex searchIndex;
    private final ThreadPoolTaskExecutor executor;
    private final ThreadPoolTaskExecutor aiExecutor;
    private final AiSettingsService aiSettings;
    private final DuplicateDetector duplicates;
    private final Messages messages;

    public DocumentProcessor(DocumentRepository documents, DocumentTextRepository texts, FileStorage storage,
                             PdfExtractor pdfExtractor, AiAnalysisService ai, BuiltinOcrService builtinOcr,
                             DocumentFacets facets,
                             SearchIndex searchIndex,
                             @Qualifier("documentExecutor") ThreadPoolTaskExecutor executor,
                             @Qualifier("aiExecutor") ThreadPoolTaskExecutor aiExecutor, AiSettingsService aiSettings,
                             DuplicateDetector duplicates, Messages messages) {
        this.duplicates = duplicates;
        this.aiExecutor = aiExecutor;
        this.aiSettings = aiSettings;
        this.messages = messages;
        this.documents = documents;
        this.texts = texts;
        this.storage = storage;
        this.pdfExtractor = pdfExtractor;
        this.ai = ai;
        this.builtinOcr = builtinOcr;
        this.facets = facets;
        this.searchIndex = searchIndex;
        this.executor = executor;
    }

    public void enqueue(String documentId) {
        executor.execute(() -> {
            try {
                process(documentId);
            } catch (RuntimeException | OutOfMemoryError | StackOverflowError e) {
                // auch Speicher- und Rekursionsfehler: ein präpariertes PDF soll als „fehlgeschlagen“ enden, nicht
                // ewig „in Arbeit“ stehen bleiben
                log.error("Verarbeitung von Dokument {} abgebrochen", documentId, e);
                finish(documentId, null, null, Msg.of("error.unexpected", Msg.detailOf(e)), null);
            }
        });
    }

    void process(String documentId) {
        Document doc = documents.findById(documentId).orElse(null);
        if (doc == null) {
            return;
        }
        doc.setStatus(DocumentStatus.PROCESSING);
        doc.setErrorMessage(null);
        documents.save(doc);
        reindex(doc);

        PdfContent pdf;
        try {
            pdf = pdfExtractor.extract(storage.resolve(doc.getStoragePath()), storage.thumbnailPath(documentId));
        } catch (PdfReadException e) {
            finish(documentId, null, null, e.msg(), null);
            return;
        }

        boolean aiEnabled = ai.isEnabled();
        boolean scan = pdf.textIsSparse() && builtinOcr.isAvailable();
        // Ohne KI liest die eingebaute Texterkennung Scans; mit KI nur, wenn zuerst ein schnelles Ergebnis gewünscht ist.
        boolean quickOcr = scan && (!aiEnabled || aiSettings.current().quickOcrFirst());
        if (!aiEnabled && !quickOcr) {
            finish(documentId, pdf, null, null, null);
            return;
        }
        // Zwischenstand sichern: Vorschaubild und Volltextsuche stehen schon bereit, während die KI noch liest.
        doc.setPageCount(pdf.pageCount());
        doc.setHasThumbnail(pdf.thumbnailCreated());
        doc.setThumbnailAt(pdf.thumbnailCreated() ? storage.thumbnailWrittenAt(doc.getId()) : null);
        applyInvoice(doc, pdf.eInvoice());
        documents.save(doc);
        texts.save(new DocumentText(documentId, pdf.text()));
        reindex(doc);

        BuiltinOcrService.Result ocr = null;
        if (quickOcr) {
            try {
                ocr = builtinOcr.transcribe(storage.resolve(doc.getStoragePath()), pdf.pageCount());
            } catch (AiException e) {
                log.warn("Texterkennung von {} fehlgeschlagen: {}", doc.getOriginalFilename(), messages.forLog(e.msg()));
                if (!aiEnabled) {
                    finish(documentId, pdf, null, Msg.of("document.error.aiFailed", e.msg()), null);
                    return;
                }
            }
            if (!aiEnabled) {
                if (ocr != null) {
                    finish(documentId, pdf, null, null, ocr);
                }
                return;
            }
            if (ocr != null && !ocr.text().isBlank()) {
                // schnelles erstes Ergebnis: der erkannte Text ist sofort durchsuchbar, die KI verfeinert danach
                Document current = documents.findById(documentId).orElse(null);
                if (current == null) {
                    return;
                }
                current.setOcrUsed(true);
                documents.save(current);
                texts.save(new DocumentText(documentId, ocr.text().strip()));
                reindex(current);
            }
        }
        BuiltinOcrService.Result quickText = ocr;
        aiExecutor.execute(() -> {
            try {
                analyze(documentId, pdf, quickText);
            } catch (RuntimeException | OutOfMemoryError | StackOverflowError e) {
                log.error("KI-Analyse von Dokument {} abgebrochen", documentId, e);
                finish(documentId, pdf, null, Msg.of("error.unexpected", Msg.detailOf(e)), quickText);
            }
        });
    }

    /**
     * Die KI-Analyse, in ihrer eigenen Warteschlange. Liegt schon ein Text der eingebauten Texterkennung vor, bekommt
     * die KI diesen Text statt der Seitenbilder – sie verfeinert dann nur noch die Erschließung, das geht schneller.
     */
    private void analyze(String documentId, PdfContent pdf, BuiltinOcrService.Result ocr) {
        Document doc = documents.findById(documentId).orElse(null);
        if (doc == null) {
            return; // inzwischen gelöscht
        }
        boolean ocrText = ocr != null && !ocr.text().isBlank();
        try {
            AiAnalysisService.Result result = ai.analyze(new AiAnalysisService.Request(
                    storage.resolve(doc.getStoragePath()), doc.getOriginalFilename(), doc.getSizeBytes(),
                    pdf.pageCount(), ocrText ? ocr.text() : pdf.text(), !ocrText && pdf.textIsSparse(),
                    doc.getMailSubject(), doc.getMailFrom(),
                    facets.correspondents(150).stream().map(FacetCount::name).toList(),
                    facets.tags(300).stream().map(FacetCount::name).toList()));
            finish(documentId, pdf, result, null, ocr);
        } catch (AiException e) {
            log.warn("KI-Analyse von {} fehlgeschlagen: {}", doc.getOriginalFilename(), messages.forLog(e.msg()));
            finish(documentId, pdf, null, Msg.of("document.error.aiFailed", e.msg()), ocr);
        }
    }

    /**
     * Schreibt das Ergebnis zurück. Das Dokument wird frisch geladen, falls es zwischenzeitlich bearbeitet wurde.
     * Fehlermeldung und Hinweise werden sprachneutral gespeichert – wer sie später liest, steht hier nicht fest.
     */
    private void finish(String documentId, PdfContent pdf, AiAnalysisService.Result aiResult, Msg error,
                        BuiltinOcrService.Result ocr) {
        Document doc = documents.findById(documentId).orElse(null);
        if (doc == null) {
            return; // während der Verarbeitung gelöscht
        }
        DocumentAnalysis analysis = aiResult == null ? null : aiResult.analysis();
        boolean transcribed = aiResult != null && aiResult.transcribed() && analysis.fullText() != null
                && !analysis.fullText().isBlank();
        String pdfText = pdf == null ? null : pdf.text();
        String localOcrText = ocr == null || ocr.text().isBlank() ? null : ocr.text().strip();
        String fullText = localOcrText == null ? pdfText : localOcrText;
        if (transcribed) {
            fullText = analysis.fullText().strip();
        }

        boolean invoice = INVOICE_CATEGORY.equals(analysis == null ? doc.getCategory() : analysis.category());
        LocalDate latestInvoiceDate = LocalDate.now().plusYears(1);
        LocalDate previousDate = doc.getDocumentDate();
        LocalDate analyzedDate = analysis == null ? null : DocumentAnalysis.parseDate(analysis.documentDate());
        boolean rejectedAnalysisDate = invoice && analyzedDate != null && analyzedDate.isAfter(latestInvoiceDate);
        if (rejectedAnalysisDate) {
            analyzedDate = null;
        }
        boolean suspectPreviousDate = invoice && previousDate != null && previousDate.isAfter(latestInvoiceDate);
        LocalDate recoveredDate = null;
        if (analyzedDate == null && (previousDate == null || suspectPreviousDate) && pdf != null
                && (pdf.eInvoice() == null || pdf.eInvoice().issueDate() == null)) {
            boolean verifyInvoiceDate = rejectedAnalysisDate || suspectPreviousDate;
            var evidence = transcribed && !verifyInvoiceDate
                    ? DocumentDateExtractor.find(latestInvoiceDate, invoice, fullText)
                    : DocumentDateExtractor.find(latestInvoiceDate, invoice, pdfText, localOcrText);
            if (evidence.rejectedInvoiceDate()) {
                verifyInvoiceDate = true;
                evidence = DocumentDateExtractor.find(latestInvoiceDate, true, pdfText, localOcrText);
            }
            recoveredDate = evidence.date();
            if (recoveredDate == null && !evidence.conflicting() && (verifyInvoiceDate || (invoice && analysis != null))
                    && builtinOcr.isAvailable()) {
                recoveredDate = dateFromInvoiceHeader(doc, latestInvoiceDate);
                doc = documents.findById(documentId).orElse(null);
                if (doc == null) {
                    return; // während der Texterkennung gelöscht
                }
            }
        }

        if (pdf != null) {
            doc.setPageCount(pdf.pageCount());
            doc.setHasThumbnail(pdf.thumbnailCreated());
            doc.setThumbnailAt(pdf.thumbnailCreated() ? storage.thumbnailWrittenAt(doc.getId()) : null);
        }
        if (pdf != null || aiResult != null) {
            doc.setOcrUsed(transcribed || localOcrText != null);
        }
        if (analysis != null) {
            doc.setTitle(clip(blankToNull(analysis.title()), 500));
            doc.setSummary(clip(blankToNull(analysis.summary()), 4000));
            doc.setCategory(clip(blankToNull(analysis.category()), 100));
            doc.setCorrespondent(clip(blankToNull(analysis.correspondent()), 255));
            doc.setLanguage(clip(blankToNull(analysis.language()), 32));
            doc.replaceTags(normalizeTags(analysis.tags()));
            doc.replaceKeyFacts(normalizeFacts(analysis.keyFacts()));
        }
        if (analyzedDate != null) {
            doc.setDocumentDate(analyzedDate);
        } else if (recoveredDate != null && Objects.equals(previousDate, doc.getDocumentDate())) {
            doc.setDocumentDate(recoveredDate);
        }
        if (doc.getTitle() == null) {
            doc.setTitle(titleFromFilename(doc.getOriginalFilename()));
        }
        if (pdf != null) {
            applyInvoice(doc, pdf.eInvoice()); // nach der KI: die Angaben der E-Rechnung sind exakt
        }
        if (error != null) {
            doc.setStatus(DocumentStatus.FAILED);
            doc.setErrorMessage(MsgCodec.encode(error));
        } else {
            doc.setStatus(aiResult != null ? DocumentStatus.INDEXED : DocumentStatus.TEXT_ONLY);
            List<Msg> notes = aiResult != null ? aiResult.notes() : ocr == null ? List.of() : ocr.notes();
            doc.setErrorMessage(MsgCodec.encode(notes));
        }
        doc.setProcessedAt(Instant.now());
        if (fullText != null) {
            texts.save(new DocumentText(documentId, fullText));
            duplicates.check(doc, fullText);
        }
        // erst in den Suchindex, dann der Endstand in die Datenbank: Wer „fertig“ sieht, findet es auch schon
        reindex(doc);
        if (analysis != null) {
            documents.saveAnalysis(doc, analysis.appointments());
        } else {
            documents.save(doc);
        }
    }

    private LocalDate dateFromInvoiceHeader(Document doc, LocalDate latestInvoiceDate) {
        try {
            String header = builtinOcr.transcribeFirstPageHeader(storage.resolve(doc.getStoragePath()));
            return DocumentDateExtractor.find(latestInvoiceDate, true, header).date();
        } catch (AiException e) {
            log.warn("Texterkennung im Rechnungskopf von Dokument {} fehlgeschlagen: {}", doc.getId(),
                    messages.forLog(e.msg()));
            return null;
        }
    }

    /**
     * Ein importiertes Dokument fertigstellen, ohne KI: Seitenzahl, Vorschaubild, Text und Suchindex. Die mitgebrachten
     * Angaben bleiben. Fehlt der Text und ist das PDF ein Scan, liest ihn die eingebaute Texterkennung im Hintergrund.
     */
    void processImported(String documentId, String knownText, boolean ocrUsed) {
        Document doc = documents.findById(documentId).orElse(null);
        if (doc == null) {
            return;
        }
        PdfContent pdf;
        try {
            pdf = pdfExtractor.extract(storage.resolve(doc.getStoragePath()), storage.thumbnailPath(documentId));
        } catch (PdfReadException e) {
            finish(documentId, null, null, e.msg(), null);
            return;
        }
        boolean hasText = knownText != null && !knownText.isBlank();
        String text = hasText ? knownText.strip() : pdf.text();
        boolean transcribe = !hasText && pdf.textIsSparse() && builtinOcr.isAvailable();
        doc.setPageCount(pdf.pageCount());
        doc.setHasThumbnail(pdf.thumbnailCreated());
        doc.setThumbnailAt(pdf.thumbnailCreated() ? storage.thumbnailWrittenAt(documentId) : null);
        doc.setOcrUsed(hasText ? ocrUsed : transcribe);
        doc.setEInvoice(pdf.eInvoice()); // die mitgebrachten Angaben bleiben, wie sie sind
        boolean analyzed = doc.getSummary() != null || doc.getCategory() != null || !doc.getTags().isEmpty();
        doc.setStatus(analyzed ? DocumentStatus.INDEXED : DocumentStatus.TEXT_ONLY);
        doc.setErrorMessage(null);
        doc.setProcessedAt(Instant.now());
        texts.save(new DocumentText(documentId, text));
        duplicates.check(doc, text);
        reindex(doc);
        documents.save(doc);
        if (transcribe) {
            retranscribe(documentId);
        }
    }

    /**
     * Liest den Text eines Scans mit der eingebauten Texterkennung neu – nach dem Umsortieren oder Entfernen von Seiten.
     * Titel, Zusammenfassung und übrige Angaben bleiben, wie sie sind. Ohne eingebaute Texterkennung bleibt der Text.
     */
    public void retranscribe(String documentId) {
        if (!builtinOcr.isAvailable()) {
            return;
        }
        executor.execute(() -> {
            Document doc = documents.findById(documentId).orElse(null);
            if (doc == null || doc.getPageCount() == null) {
                return;
            }
            try {
                BuiltinOcrService.Result ocr = builtinOcr.transcribe(storage.resolve(doc.getStoragePath()),
                        doc.getPageCount());
                if (!ocr.text().isBlank()) {
                    texts.save(new DocumentText(documentId, ocr.text()));
                    reindex(doc);
                }
            } catch (AiException | RuntimeException e) {
                log.warn("Texterkennung von Dokument {} nach Seitenänderung fehlgeschlagen: {}", documentId,
                        e.toString());
            }
        });
    }

    public void reindex(Document doc) {
        String text = texts.findById(doc.getId()).map(DocumentText::content).orElse("");
        searchIndex.index(doc, text);
    }

    /** Dokumentart einer E-Rechnung – der Name aus der Liste der KI (AiAnalysisService.CATEGORIES). */
    static final String INVOICE_CATEGORY = "Rechnung";

    /**
     * Die exakten Angaben einer E-Rechnung übernehmen: Dokumentart (außer bei Gutschriften), Absender (Verkäufer) und
     * Rechnungsdatum. Die KI
     * kann sich verlesen, die XML-Datei nicht. Hat die KI keinen Titel gefunden, wird er „Verkäufer · Nummer“.
     */
    private void applyInvoice(Document doc, de.aidocuments.einvoice.EInvoice invoice) {
        doc.setEInvoice(invoice);
        if (invoice == null) {
            return;
        }
        if (!invoice.creditNote()) {
            doc.setCategory(INVOICE_CATEGORY); // eine Gutschrift ist keine – deren Dokumentart bestimmt die Analyse
        }
        String seller = invoice.seller() == null ? null : blankToNull(invoice.seller().name());
        if (seller != null) {
            doc.setCorrespondent(clip(knownSpelling(seller), 255));
        }
        if (invoice.issueDate() != null) {
            doc.setDocumentDate(invoice.issueDate());
        }
        boolean titleFromFile = doc.getTitle() == null
                || doc.getTitle().equals(titleFromFilename(doc.getOriginalFilename()));
        if (titleFromFile && seller != null && invoice.number() != null) {
            doc.setTitle(clip(seller + " · " + invoice.number(), 500));
        }
    }

    /** Steht der Absender schon so ähnlich im Archiv (nur Groß-/Kleinschreibung, Leerraum), gilt diese Schreibweise. */
    private String knownSpelling(String name) {
        String wanted = name.replaceAll("\\s+", " ").strip();
        return facets.correspondents(500).stream().map(FacetCount::name)
                .filter(known -> known != null && known.replaceAll("\\s+", " ").strip().equalsIgnoreCase(wanted))
                .findFirst().orElse(wanted);
    }

    static Set<String> normalizeTags(List<String> tags) {
        Set<String> result = new LinkedHashSet<>();
        if (tags != null) {
            for (String tag : tags) {
                if (tag == null) {
                    continue;
                }
                String cleaned = tag.strip().toLowerCase(Locale.GERMAN).replaceAll("\\s+", " ");
                if (!cleaned.isEmpty() && cleaned.length() <= 100 && result.size() < 12) {
                    result.add(cleaned);
                }
            }
        }
        return result;
    }

    private static List<KeyFact> normalizeFacts(List<DocumentAnalysis.Fact> facts) {
        if (facts == null) {
            return List.of();
        }
        return facts.stream()
                .filter(Objects::nonNull)
                .filter(f -> f.label() != null && !f.label().isBlank() && f.value() != null && !f.value().isBlank())
                .limit(12)
                .map(f -> new KeyFact(clip(f.label().strip(), 200), clip(f.value().strip(), 1000)))
                .toList();
    }

    static String titleFromFilename(String filename) {
        String name = filename.replaceAll("(?i)\\.pdf$", "").replace('_', ' ').strip();
        return name.isEmpty() ? filename : name;
    }

    private static String blankToNull(String value) {
        return value == null || value.isBlank() ? null : value.strip();
    }

    private static String clip(String value, int max) {
        return value == null || value.length() <= max ? value : value.substring(0, max - 1) + "…";
    }
}
