package de.aidocuments.document;

import de.aidocuments.area.AreaAccess;
import de.aidocuments.web.ApiException;
import java.time.YearMonth;
import java.util.List;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/** Kalenderansicht: KI-Termine aller sichtbaren, aktiven Dokumente eines Monats. */
@RestController
public class CalendarController {

    private final DocumentRepository documents;
    private final AreaAccess areaAccess;

    public CalendarController(DocumentRepository documents, AreaAccess areaAccess) {
        this.documents = documents;
        this.areaAccess = areaAccess;
    }

    @GetMapping("/api/calendar")
    public List<CalendarEntry> calendar(@RequestParam String month) {
        if (!month.matches("[1-9][0-9]{3}-(0[1-9]|1[0-2])")) {
            throw ApiException.badRequest("error.validation.invalid");
        }
        return documents.findCalendarEntries(YearMonth.parse(month), areaAccess.visible());
    }
}
