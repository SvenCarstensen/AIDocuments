package de.aidocuments.document;

/** Termin im Dokument, mit der Uhrzeit wie angegeben und ohne Zeitzonenumrechnung. */
public record CalendarEntry(String documentId, String documentTitle, String date, String time, String title,
                            String location) {
}
