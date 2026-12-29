-- Sperrzeile für die Ersteinrichtung bei mehreren gleichzeitigen Anfragen.
CREATE TABLE initial_setup_lock (
    id INTEGER PRIMARY KEY
);

INSERT INTO initial_setup_lock (id) VALUES (1);
