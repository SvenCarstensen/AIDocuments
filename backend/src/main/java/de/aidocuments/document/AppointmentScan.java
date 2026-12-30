package de.aidocuments.document;

import de.aidocuments.ai.AiAnalysisService;
import de.aidocuments.ai.AiException;
import de.aidocuments.settings.AiSettingsService;
import de.aidocuments.settings.AiSettingsService.Effective;
import de.aidocuments.web.ApiException;
import java.util.List;
import java.util.concurrent.RejectedExecutionException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor;
import org.springframework.stereotype.Service;

/** Ein gemeinsamer Lauf für alle Administratoren. Die normale Dokumentverarbeitung bleibt unberührt. */
@Service
public class AppointmentScan {

    public enum State { IDLE, RUNNING, STOPPING, CANCELLED, COMPLETED }

    public record Progress(boolean enabled, State state, int total, int processed, int added, int failed, int skipped) {
    }

    private static final Logger log = LoggerFactory.getLogger(AppointmentScan.class);

    private final DocumentRepository documents;
    private final DocumentTextRepository texts;
    private final FileStorage storage;
    private final AiAnalysisService ai;
    private final AiSettingsService settings;
    private final ThreadPoolTaskExecutor executor;

    private State state = State.IDLE;
    private int total;
    private int processed;
    private int added;
    private int failed;
    private int skipped;

    public AppointmentScan(DocumentRepository documents, DocumentTextRepository texts, FileStorage storage,
                           AiAnalysisService ai, AiSettingsService settings,
                           @Qualifier("aiExecutor") ThreadPoolTaskExecutor executor) {
        this.documents = documents;
        this.texts = texts;
        this.storage = storage;
        this.ai = ai;
        this.settings = settings;
        this.executor = executor;
    }

    public synchronized Progress start() {
        if (state == State.RUNNING || state == State.STOPPING) {
            return status();
        }
        Effective config = settings.current();
        if (!config.enabled()) {
            throw ApiException.badRequest("ai.error.notConfigured");
        }
        List<String> ids = documents.indexedIds();
        total = ids.size();
        processed = added = failed = skipped = 0;
        state = State.RUNNING;
        schedule(ids, config);
        return status();
    }

    public synchronized Progress status() {
        return new Progress(settings.current().enabled(), state, total, processed, added, failed, skipped);
    }

    public synchronized Progress cancel() {
        if (state == State.RUNNING) {
            state = State.STOPPING;
        }
        return status();
    }

    /** Immer nur ein Dokument einreihen, damit neue Uploads zwischendurch an die Reihe kommen. */
    private void schedule(List<String> ids, Effective config) {
        if (processed == total) {
            state = State.COMPLETED;
        } else if (state == State.STOPPING) {
            state = State.CANCELLED;
        } else {
            try {
                executor.execute(() -> step(ids, config));
            } catch (RejectedExecutionException e) {
                state = State.CANCELLED;
                log.warn("Terminsuche konnte nicht fortgesetzt werden");
            }
        }
    }

    private void step(List<String> ids, Effective config) {
        String id;
        synchronized (this) {
            if (state == State.STOPPING || !config.equals(settings.current())) {
                state = State.CANCELLED;
                return;
            }
            id = ids.get(processed);
        }

        Integer result = null;
        try {
            result = process(id, config);
        } catch (AiException | RuntimeException e) {
            log.warn("Terminsuche für ein Dokument fehlgeschlagen ({})", e.getClass().getSimpleName());
        }
        synchronized (this) {
            if (result == null) {
                failed++;
            } else if (result < 0) {
                skipped++;
            } else {
                added += result;
            }
            processed++;
            schedule(ids, config);
        }
    }

    private int process(String id, Effective config) throws AiException {
        Document doc = documents.findById(id).orElse(null);
        if (doc == null || doc.getStatus() != DocumentStatus.INDEXED) {
            return -1;
        }
        String text = texts.findById(id).map(DocumentText::content).orElse("");
        int pages = doc.getPageCount() == null ? 0 : doc.getPageCount();
        var events = ai.findAppointments(config, text, storage.resolve(doc.getStoragePath()), pages, doc.isOcrUsed());
        return events.isEmpty() ? 0 : documents.addAppointments(doc, events);
    }
}
