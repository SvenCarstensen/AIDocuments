package de.aidocuments.document;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

import de.aidocuments.ai.AiAnalysisService;
import de.aidocuments.ai.AiException;
import de.aidocuments.ai.DocumentAnalysis.Appointment;
import de.aidocuments.document.AppointmentScan.Progress;
import de.aidocuments.document.AppointmentScan.State;
import de.aidocuments.i18n.Msg;
import de.aidocuments.settings.AiSettingsService;
import de.aidocuments.settings.AiSettingsService.Effective;
import de.aidocuments.web.ApiException;
import java.nio.file.Path;
import java.util.ArrayDeque;
import java.util.List;
import java.util.Optional;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor;

class AppointmentScanTest {

    private final DocumentRepository documents = mock(DocumentRepository.class);
    private final DocumentTextRepository texts = mock(DocumentTextRepository.class);
    private final FileStorage storage = mock(FileStorage.class);
    private final AiAnalysisService ai = mock(AiAnalysisService.class);
    private final AiSettingsService settings = mock(AiSettingsService.class);
    private final Effective config = mock(Effective.class);
    private final ThreadPoolTaskExecutor executor = mock(ThreadPoolTaskExecutor.class);
    private final ArrayDeque<Runnable> queue = new ArrayDeque<>();
    private final AppointmentScan service = new AppointmentScan(documents, texts, storage, ai, settings, executor);

    @BeforeEach
    void setUp() {
        when(settings.current()).thenReturn(config);
        when(config.enabled()).thenReturn(true);
        doAnswer(inv -> queue.add(inv.getArgument(0))).when(executor).execute(any(Runnable.class));
    }

    private Document document(String id, DocumentStatus status) {
        Document doc = new Document(id, id + ".pdf", id + ".pdf", "hash", 123, DocumentSource.UPLOAD);
        doc.setStatus(status);
        doc.setPageCount(2);
        when(documents.findById(id)).thenReturn(Optional.of(doc));
        when(storage.resolve(id + ".pdf")).thenReturn(Path.of(id + ".pdf"));
        return doc;
    }

    @Test
    void disabledThrowsAndEmptyCompletesImmediately() {
        when(config.enabled()).thenReturn(false);
        assertThatThrownBy(service::start).isInstanceOf(ApiException.class);
        assertThat(service.status().state()).isEqualTo(State.IDLE);
        when(config.enabled()).thenReturn(true);
        assertThat(service.start()).isEqualTo(new Progress(true, State.COMPLETED, 0, 0, 0, 0, 0));
        assertThat(queue).isEmpty();
    }

    @Test
    void oneAtATimeWithDuplicateStartFailuresAndScansWithoutText() throws Exception {
        when(documents.indexedIds()).thenReturn(List.of("missing", "textOnly", "bad", "ok", "scan"));
        document("textOnly", DocumentStatus.TEXT_ONLY);
        document("bad", DocumentStatus.INDEXED);
        Document ok = document("ok", DocumentStatus.INDEXED);
        document("scan", DocumentStatus.INDEXED);
        when(texts.findById("ok")).thenReturn(Optional.of(new DocumentText("ok", "Volltext")));
        when(ai.findAppointments(config, "", Path.of("bad.pdf"), 2, false))
                .thenThrow(new AiException(Msg.of("ai.error.noAnswer")));
        var found = List.of(new Appointment("Abgabe", "2029-01-02", "", ""));
        when(ai.findAppointments(config, "Volltext", Path.of("ok.pdf"), 2, false)).thenReturn(found);
        when(documents.addAppointments(ok, found)).thenReturn(1);

        var started = service.start();
        assertThat(service.start()).isEqualTo(started);
        for (int i = 0; i < 5; i++) {
            assertThat(queue).hasSize(1);
            queue.remove().run();
        }
        assertThat(queue).isEmpty();
        assertThat(service.status()).isEqualTo(new Progress(true, State.COMPLETED, 5, 5, 1, 1, 2));
        verify(ai).findAppointments(config, "", Path.of("scan.pdf"), 2, false);
        verify(documents).addAppointments(ok, found);
    }

    @Test
    void cancelAfterFirstDocumentAndStopOnChangedConfiguration() {
        when(documents.indexedIds()).thenReturn(List.of("1", "2"));
        document("1", DocumentStatus.INDEXED);
        service.start();
        queue.remove().run();
        assertThat(service.cancel().state()).isEqualTo(State.STOPPING);
        queue.remove().run();
        assertThat(service.status()).isEqualTo(new Progress(true, State.CANCELLED, 2, 1, 0, 0, 0));

        service.start();
        Effective changed = mock(Effective.class);
        when(settings.current()).thenReturn(changed);
        queue.remove().run();
        assertThat(service.status()).isEqualTo(new Progress(false, State.CANCELLED, 2, 0, 0, 0, 0));
        assertThat(queue).isEmpty();
    }

    @Test
    void queuedScanCanBeCancelledBeforeAnyAiRequest() {
        when(documents.indexedIds()).thenReturn(List.of("1"));
        service.start();
        service.cancel();
        queue.remove().run();
        assertThat(service.status().state()).isEqualTo(State.CANCELLED);
        verifyNoInteractions(texts, ai);
    }
}
