package de.aidocuments.document;

import static de.aidocuments.persistence.Db.enumValue;
import static de.aidocuments.persistence.Db.fromJson;
import static de.aidocuments.persistence.Db.instant;
import static de.aidocuments.persistence.Db.millis;
import static de.aidocuments.persistence.Db.name;
import static de.aidocuments.persistence.Db.nullableInt;
import static de.aidocuments.persistence.Db.toJson;

import com.fasterxml.jackson.core.type.TypeReference;
import de.aidocuments.ai.DocumentAnalysis;
import de.aidocuments.ai.DocumentAnalysis.Appointment;
import de.aidocuments.persistence.Db;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Instant;
import java.time.LocalDate;
import java.time.YearMonth;
import java.util.ArrayList;
import java.util.Collection;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;
import org.springframework.transaction.annotation.Transactional;

/**
 * Dokumente in der Tabelle {@code documents}; gelöschte liegen bis zum endgültigen Entfernen mit denselben Spalten
 * in {@code deleted_documents} (Papierkorb).
 */
@Repository
public class DocumentRepository {

    private static final String TABLE = "documents";
    private static final String TRASH = "deleted_documents";
    private static final TypeReference<LinkedHashSet<String>> STRING_SET = new TypeReference<>() { };
    private static final TypeReference<List<KeyFact>> KEY_FACTS = new TypeReference<>() { };

    private final Db db;
    private final JdbcClient jdbc;
    private final de.aidocuments.retention.RetentionRules retention;

    public DocumentRepository(Db db, de.aidocuments.retention.RetentionRules retention) {
        this.db = db;
        this.jdbc = db.jdbc();
        this.retention = retention;
    }

    public Optional<Document> findById(String id) {
        return jdbc.sql("SELECT * FROM documents WHERE id = ?").param(id).query(DocumentRepository::map).optional();
    }

    public List<Document> findAllById(Collection<String> ids) {
        if (ids.isEmpty()) {
            return List.of();
        }
        return jdbc.sql("SELECT * FROM documents WHERE id IN (:ids)").param("ids", ids)
                .query(DocumentRepository::map).list();
    }

    public List<Document> findAll() {
        return jdbc.sql("SELECT * FROM documents ORDER BY created_at").query(DocumentRepository::map).list();
    }

    public long count() {
        return jdbc.sql("SELECT COUNT(*) FROM documents").query(Long.class).single();
    }

    public Optional<Document> findBySha256(String sha256) {
        return jdbc.sql("SELECT * FROM documents WHERE sha256 = ?").param(sha256)
                .query(DocumentRepository::map).optional();
    }

    public List<Document> findByStatusIn(Collection<DocumentStatus> statuses) {
        return jdbc.sql("SELECT * FROM documents WHERE status IN (:statuses) ORDER BY created_at")
                .param("statuses", names(statuses)).query(DocumentRepository::map).list();
    }

    public List<String> indexedIds() {
        return jdbc.sql("SELECT id FROM documents WHERE status = 'INDEXED' ORDER BY created_at, id")
                .query(String.class).list();
    }

    public long countByStatusIn(Collection<DocumentStatus> statuses) {
        return jdbc.sql("SELECT COUNT(*) FROM documents WHERE status IN (:statuses)")
                .param("statuses", names(statuses)).query(Long.class).single();
    }

    /** Zähler für die Oberfläche, beschränkt auf Bereiche ({@code null} = alle). */
    public long countVisible(Collection<DocumentStatus> statuses, boolean duplicatesOnly, java.util.Set<String> areas) {
        if (areas != null && areas.isEmpty()) {
            return 0;
        }
        StringBuilder sql = new StringBuilder("SELECT COUNT(*) FROM documents WHERE 1 = 1");
        if (statuses != null) {
            sql.append(" AND status IN (:statuses)");
        }
        if (duplicatesOnly) {
            sql.append(" AND duplicate_of IS NOT NULL");
        }
        if (areas != null) {
            sql.append(" AND area_id IN (:areas)");
        }
        var spec = jdbc.sql(sql.toString());
        if (statuses != null) {
            spec = spec.param("statuses", names(statuses));
        }
        if (areas != null) {
            spec = spec.param("areas", areas);
        }
        return spec.query(Long.class).single();
    }

    public long countByMailAccountId(String mailAccountId) {
        return jdbc.sql("SELECT COUNT(*) FROM documents WHERE mail_account_id = ?").param(mailAccountId)
                .query(Long.class).single();
    }

    /** Die zuletzt fertig bearbeiteten Dokumente, neueste zuerst – Grundlage der Restzeit-Schätzung. */
    public List<Document> findTop25ByProcessedAtNotNullOrderByProcessedAtDesc() {
        return jdbc.sql("SELECT * FROM documents WHERE processed_at IS NOT NULL ORDER BY processed_at DESC LIMIT 25")
                .query(DocumentRepository::map).list();
    }

    public List<Document> findByFingerprintIsNotNull() {
        return jdbc.sql("SELECT * FROM documents WHERE fingerprint IS NOT NULL ORDER BY created_at")
                .query(DocumentRepository::map).list();
    }

    public List<Document> findByDuplicateOf(String duplicateOf) {
        return jdbc.sql("SELECT * FROM documents WHERE duplicate_of = ?").param(duplicateOf)
                .query(DocumentRepository::map).list();
    }

    public long countByDuplicateOfIsNotNull() {
        return jdbc.sql("SELECT COUNT(*) FROM documents WHERE duplicate_of IS NOT NULL").query(Long.class).single();
    }

    public Document save(Document doc) {
        applyRetention(TABLE, doc);
        db.upsert(TABLE, columns(doc));
        return doc;
    }

    /** Nur eine gelieferte Terminliste ersetzt die bisherigen Termine. Eine leere Liste entfernt sie alle. */
    @Transactional
    public void saveAnalysis(Document doc, List<Appointment> appointments) {
        save(doc);
        if (appointments == null) {
            return;
        }
        deleteAppointments(doc.getId());
        int position = 0;
        for (Appointment event : appointments) {
            insertAppointment(doc.getId(), position++, event);
        }
    }

    /** Ergänzt ausschließlich Kalenderzeilen. Bei zwischenzeitlich geändertem PDF oder neuer Analyse entfällt der
     * Schreibvorgang (-1). Titel, Metadaten und Aufbewahrungsfristen des Dokuments werden nie gespeichert. */
    @Transactional
    public int addAppointments(Document snapshot, List<Appointment> events) {
        String id = snapshot.getId();
        Document current = findById(id).orElse(null);
        if (current == null || current.getStatus() != DocumentStatus.INDEXED
                || !Objects.equals(current.getSha256(), snapshot.getSha256())
                || !Objects.equals(millis(current.getProcessedAt()), millis(snapshot.getProcessedAt()))
                || !Objects.equals(millis(current.getModifiedAt()), millis(snapshot.getModifiedAt()))) {
            return -1;
        }
        List<Appointment> saved = jdbc.sql("""
                SELECT title, event_date, event_time, location FROM document_appointments WHERE document_id = ?
                """).param(id).query((rs, row) -> new Appointment(rs.getString("title"), rs.getString("event_date"),
                rs.getString("event_time"), rs.getString("location"))).list();

        // Erst gleiche Titel zuordnen. Formuliert die KI anders, deckt jeder übrige Eintrag genau einen
        // Treffer zur selben Zeit ab. So bleiben auch mehrere Fristen ohne Uhrzeit am selben Tag möglich.
        var additions = new ArrayList<>(events);
        var unmatched = new ArrayList<Appointment>();
        for (Appointment old : saved) {
            if (!removeMatch(additions, old, true)) {
                unmatched.add(old);
            }
        }
        for (Appointment old : unmatched) {
            removeMatch(additions, old, false);
        }

        int position = saved.size();
        for (Appointment event : additions) {
            if (position >= DocumentAnalysis.MAX_APPOINTMENTS) {
                break;
            }
            insertAppointment(id, position++, event);
        }
        return position - saved.size();
    }

    private static boolean removeMatch(List<Appointment> candidates, Appointment old, boolean matchTitle) {
        return candidates.stream()
                .filter(event -> event.date().equals(old.date()) && event.time().equals(old.time()))
                .filter(event -> !matchTitle || event.title().equalsIgnoreCase(old.title()))
                .findFirst().map(candidates::remove).orElse(false);
    }

    private void insertAppointment(String id, int position, Appointment event) {
        jdbc.sql("""
                INSERT INTO document_appointments
                    (document_id, position_in_doc, event_date, event_time, title, location)
                VALUES (?, ?, ?, ?, ?, ?)
                """).params(id, position, event.date(), event.time(), event.title(), event.location()).update();
    }

    void deleteAppointments(String documentId) {
        jdbc.sql("DELETE FROM document_appointments WHERE document_id = ?").param(documentId).update();
    }

    /** Der Bereich und der Titel stammen immer vom aktuellen Dokument. Der Papierkorb bleibt außen vor. */
    public List<CalendarEntry> findCalendarEntries(YearMonth month, java.util.Set<String> areas) {
        if (areas != null && areas.isEmpty()) {
            return List.of();
        }
        String sql = """
                SELECT a.document_id, COALESCE(NULLIF(d.title, ''), d.original_filename) AS document_title,
                       a.event_date, a.event_time, a.title, a.location
                FROM document_appointments a JOIN documents d ON d.id = a.document_id
                WHERE a.event_date BETWEEN :first AND :last
                """
                + (areas != null ? " AND d.area_id IN (:areas)" : "")
                + " ORDER BY a.event_date, a.event_time, a.title, a.document_id, a.position_in_doc";
        var spec = jdbc.sql(sql).param("first", month.atDay(1).toString()).param("last", month.atEndOfMonth().toString());
        if (areas != null) {
            spec = spec.param("areas", areas);
        }
        return spec.query((rs, row) -> new CalendarEntry(rs.getString("document_id"), rs.getString("document_title"),
                rs.getString("event_date"), rs.getString("event_time"), rs.getString("title"), rs.getString("location")))
                .list();
    }

    /**
     * Die Aufbewahrungsfrist mitschreiben: der späteste Termin aus dem gespeicherten Stand, dem geladenen Stand und den
     * geltenden Regeln. So wird sie nie früher – auch nicht über eine veraltete Kopie des Dokuments oder eine
     * geänderte Kategorie.
     */
    private void applyRetention(String table, Document doc) {
        LocalDate stored = jdbc.sql("SELECT retain_until FROM " + table + " WHERE id = ?").param(doc.getId())
                .query(String.class).optional().map(LocalDate::parse).orElse(null);
        LocalDate due = retention.due(doc.getCategory(),
                de.aidocuments.retention.RetentionRules.baseDate(doc.getDocumentDate(), doc.getCreatedAt()));
        doc.setRetainUntil(de.aidocuments.retention.RetentionRules.later(
                de.aidocuments.retention.RetentionRules.later(stored, doc.getRetainUntil()), due));
    }

    /**
     * Nach einer neuen oder verlängerten Regel: die Frist aller Dokumente der Kategorie (auch im Papierkorb) neu
     * bestimmen – nur nach hinten.
     *
     * @return wie viele Dokumente (ohne Papierkorb) die Kategorie haben
     */
    public int applyRetentionRule(String category) {
        int count = 0;
        for (String table : List.of(TABLE, TRASH)) {
            List<Document> docs = jdbc.sql("SELECT * FROM " + table + " WHERE LOWER(category) = LOWER(?)")
                    .param(category.strip()).query(DocumentRepository::map).list();
            for (Document doc : docs) {
                LocalDate due = retention.due(doc.getCategory(),
                        de.aidocuments.retention.RetentionRules.baseDate(doc.getDocumentDate(), doc.getCreatedAt()));
                if (due != null) {
                    jdbc.sql("UPDATE " + table + " SET retain_until = ? WHERE id = ? AND (retain_until IS NULL OR retain_until < ?)")
                            .param(due.toString()).param(doc.getId()).param(due.toString()).update();
                }
            }
            if (table.equals(TABLE)) {
                count = docs.size();
            }
        }
        return count;
    }

    /** Dokumente mit wichtigen Angaben (für Terminvorschläge) in den sichtbaren Bereichen; {@code null} = alle. */
    public List<Document> findWithKeyFacts(java.util.Set<String> areas) {
        if (areas != null && areas.isEmpty()) {
            return List.of();
        }
        String sql = "SELECT * FROM documents WHERE key_facts IS NOT NULL AND key_facts <> '[]'"
                + (areas != null ? " AND area_id IN (:areas)" : "");
        var spec = jdbc.sql(sql);
        if (areas != null) {
            spec = spec.param("areas", areas);
        }
        return spec.query(DocumentRepository::map).list();
    }

    /**
     * Ein Dokument mit derselben E-Rechnung (Verkäufer, Nummer, Datum – siehe {@code EInvoice.identity}) im selben
     * Bereich: Ob es sie in einem anderen gibt, soll niemand erfahren, der ihn nicht sehen darf.
     */
    public Optional<Document> findByEInvoiceKey(String key, String areaId) {
        return jdbc.sql("SELECT * FROM documents WHERE e_invoice_key = :key"
                        + (areaId == null ? " AND area_id IS NULL" : " AND area_id = :area")
                        + " ORDER BY created_at LIMIT 1")
                .param("key", key).params(areaId == null ? java.util.Map.of() : java.util.Map.of("area", areaId))
                .query(DocumentRepository::map).optional();
    }

    public long countByCategory(String category) {
        return jdbc.sql("SELECT COUNT(*) FROM documents WHERE LOWER(category) = LOWER(?)").param(category.strip())
                .query(Long.class).single();
    }

    /** Dokumente, deren Frist vor {@code today} endete – sie dürfen jetzt gelöscht werden. */
    public java.util.Set<String> idsWithRetentionExpired(LocalDate today, java.util.Set<String> areas) {
        if (areas != null && areas.isEmpty()) {
            return java.util.Set.of();
        }
        var spec = jdbc.sql("SELECT id FROM documents WHERE retain_until IS NOT NULL AND retain_until < :today"
                + (areas != null ? " AND area_id IN (:areas)" : "")).param("today", today.toString());
        if (areas != null) {
            spec = spec.param("areas", areas);
        }
        return new java.util.HashSet<>(spec.query(String.class).list());
    }

    public void delete(Document doc) {
        jdbc.sql("DELETE FROM documents WHERE id = ?").param(doc.getId()).update();
    }

    /** Beim Löschen eines Postfachs: Dokumente bleiben, verlieren aber den Verweis darauf. */
    public void clearMailAccount(String mailAccountId) {
        jdbc.sql("UPDATE documents SET mail_account_id = NULL WHERE mail_account_id = ?").param(mailAccountId).update();
    }

    // ---- Papierkorb ----

    public void saveToTrash(Document doc) {
        applyRetention(TABLE, doc);
        db.upsert(TRASH, columns(doc));
    }

    public Optional<Document> findInTrash(String id) {
        return jdbc.sql("SELECT * FROM deleted_documents WHERE id = ?").param(id)
                .query(DocumentRepository::map).optional();
    }

    public List<Document> findInTrashDeletedBefore(Instant limit) {
        return jdbc.sql("SELECT * FROM deleted_documents WHERE deleted_at < ?").param(limit.toEpochMilli())
                .query(DocumentRepository::map).list();
    }

    public void removeFromTrash(String id) {
        jdbc.sql("DELETE FROM deleted_documents WHERE id = ?").param(id).update();
    }

    // ---- Abbildung Zeile ↔ Dokument ----

    private static List<String> names(Collection<DocumentStatus> statuses) {
        return statuses.stream().map(Enum::name).toList();
    }

    private static Map<String, Object> columns(Document doc) {
        Map<String, Object> c = new LinkedHashMap<>();
        c.put("id", doc.getId());
        c.put("original_filename", doc.getOriginalFilename());
        c.put("storage_path", doc.getStoragePath());
        c.put("sha256", doc.getSha256());
        c.put("size_bytes", doc.getSizeBytes());
        c.put("page_count", doc.getPageCount());
        c.put("source", name(doc.getSource()));
        c.put("status", name(doc.getStatus()));
        c.put("error_message", doc.getErrorMessage());
        c.put("title", doc.getTitle());
        c.put("summary", doc.getSummary());
        c.put("category", doc.getCategory());
        c.put("correspondent", doc.getCorrespondent());
        c.put("document_date", doc.getDocumentDate() == null ? null : doc.getDocumentDate().toString());
        c.put("language", doc.getLanguage());
        c.put("ocr_used", doc.isOcrUsed());
        c.put("has_thumbnail", doc.isHasThumbnail());
        c.put("area_id", doc.getAreaId());
        c.put("retain_until", doc.getRetainUntil() == null ? null : doc.getRetainUntil().toString());
        c.put("mail_account_id", doc.getMailAccountId());
        c.put("mail_subject", doc.getMailSubject());
        c.put("mail_from", doc.getMailFrom());
        c.put("mail_received_at", millis(doc.getMailReceivedAt()));
        c.put("created_at", millis(doc.getCreatedAt()));
        c.put("processed_at", millis(doc.getProcessedAt()));
        c.put("original_storage_path", doc.getOriginalStoragePath());
        c.put("modified_at", millis(doc.getModifiedAt()));
        c.put("thumbnail_at", millis(doc.getThumbnailAt()));
        c.put("deleted_at", millis(doc.getDeletedAt()));
        c.put("fingerprint", toJson(doc.getFingerprint()));
        c.put("duplicate_of", doc.getDuplicateOf());
        c.put("not_duplicate_of", doc.getNotDuplicateOf().isEmpty() ? null : toJson(doc.getNotDuplicateOf()));
        c.put("tags", toJson(doc.getTags()));
        c.put("key_facts", toJson(doc.getKeyFacts()));
        c.put("e_invoice", doc.getEInvoice() == null ? null : toJson(doc.getEInvoice()));
        c.put("e_invoice_key", doc.getEInvoice() == null ? null : doc.getEInvoice().identity());
        return c;
    }

    private static Document map(ResultSet rs, int row) throws SQLException {
        Document doc = new Document();
        doc.restoreIdentity(rs.getString("id"), rs.getString("original_filename"), rs.getString("storage_path"),
                rs.getString("sha256"), enumValue(rs, "source", DocumentSource.class), instant(rs, "created_at"));
        doc.setSizeBytes(rs.getLong("size_bytes"));
        doc.setPageCount(nullableInt(rs, "page_count"));
        doc.setStatus(enumValue(rs, "status", DocumentStatus.class));
        doc.setErrorMessage(rs.getString("error_message"));
        doc.setTitle(rs.getString("title"));
        doc.setSummary(rs.getString("summary"));
        doc.setCategory(rs.getString("category"));
        doc.setCorrespondent(rs.getString("correspondent"));
        String date = rs.getString("document_date");
        doc.setDocumentDate(date == null ? null : LocalDate.parse(date));
        doc.setLanguage(rs.getString("language"));
        doc.setOcrUsed(rs.getBoolean("ocr_used"));
        doc.setHasThumbnail(rs.getBoolean("has_thumbnail"));
        doc.setAreaId(rs.getString("area_id"));
        String retainUntil = rs.getString("retain_until");
        doc.setRetainUntil(retainUntil == null ? null : LocalDate.parse(retainUntil));
        doc.setMailOrigin(rs.getString("mail_account_id"), rs.getString("mail_subject"), rs.getString("mail_from"),
                instant(rs, "mail_received_at"));
        doc.setProcessedAt(instant(rs, "processed_at"));
        doc.setOriginalStoragePath(rs.getString("original_storage_path"));
        doc.setModifiedAt(instant(rs, "modified_at"));
        doc.setThumbnailAt(instant(rs, "thumbnail_at"));
        doc.setDeletedAt(instant(rs, "deleted_at"));
        doc.setFingerprint(fromJson(rs.getString("fingerprint"), ContentFingerprint.class));
        doc.setDuplicateOf(rs.getString("duplicate_of"));
        doc.restoreNotDuplicateOf(fromJson(rs.getString("not_duplicate_of"), STRING_SET));
        LinkedHashSet<String> tags = fromJson(rs.getString("tags"), STRING_SET);
        doc.replaceTags(tags == null ? List.of() : tags);
        List<KeyFact> facts = fromJson(rs.getString("key_facts"), KEY_FACTS);
        doc.replaceKeyFacts(facts == null ? new ArrayList<>() : facts);
        doc.setEInvoice(fromJson(rs.getString("e_invoice"), de.aidocuments.einvoice.EInvoice.class));
        return doc;
    }
}
