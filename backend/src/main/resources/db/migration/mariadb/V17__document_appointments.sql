-- KI-Termine bleiben bis zum endgültigen Löschen eines Dokuments erhalten.
-- Die Kalenderabfrage berücksichtigt nur Dokumente außerhalb des Papierkorbs.
CREATE TABLE document_appointments (
    document_id     VARCHAR(64)  NOT NULL,
    position_in_doc INTEGER      NOT NULL,
    event_date      VARCHAR(10)  NOT NULL,
    event_time      VARCHAR(5)   NOT NULL,
    title           VARCHAR(200) NOT NULL,
    location        VARCHAR(200) NOT NULL,
    PRIMARY KEY (document_id, position_in_doc)
);
CREATE INDEX document_appointments_date ON document_appointments (event_date, event_time);
