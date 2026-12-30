// Die Daten des Servers – dieselben Typen wie frontend/src/lib/api.ts.

typedef Json = Map<String, dynamic>;

String? _s(Object? v) => v as String?;
int? _i(Object? v) => (v as num?)?.toInt();
double? _d(Object? v) => (v as num?)?.toDouble();
bool _b(Object? v) => v == true;
List<String> _strings(Object? v) => (v as List?)?.map((e) => e.toString()).toList() ?? const [];
List<T> _list<T>(Object? v, T Function(Json) f) => (v as List?)?.map((e) => f(e as Json)).toList() ?? <T>[];

enum Role { ADMIN, USER }

enum Permission { READ, EDIT, DELETE }

Permission _permission(Object? v) => Permission.values.firstWhere((p) => p.name == v, orElse: () => Permission.READ);

class User {
  User.fromJson(Json j)
      : id = j['id'],
        username = j['username'],
        role = j['role'] == 'ADMIN' ? Role.ADMIN : Role.USER,
        enabled = _b(j['enabled']),
        createdAt = _s(j['createdAt']),
        lastLoginAt = _s(j['lastLoginAt']),
        twoFactorEnabled = _b(j['twoFactorEnabled']),
        email = _s(j['email']),
        notifyNewDocuments = _b(j['notifyNewDocuments']),
        notifyAdmin = _b(j['notifyAdmin']);
  final String id;
  final String username;
  final Role role;
  final bool enabled;
  final String? createdAt;
  final String? lastLoginAt;
  final bool twoFactorEnabled;
  final String? email;
  final bool notifyNewDocuments;
  final bool notifyAdmin;
  bool get isAdmin => role == Role.ADMIN;
}

class AuthStatus {
  AuthStatus({required this.setupRequired, this.user});
  AuthStatus.fromJson(Json j)
      : setupRequired = _b(j['setupRequired']),
        user = j['user'] == null ? null : User.fromJson(j['user']);
  final bool setupRequired;
  final User? user;
}

class TwoFactorStatus {
  TwoFactorStatus.fromJson(Json j)
      : enabled = _b(j['enabled']),
        recoveryCodesLeft = _i(j['recoveryCodesLeft']) ?? 0;
  final bool enabled;
  final int recoveryCodesLeft;
}

class TwoFactorSetup {
  TwoFactorSetup.fromJson(Json j)
      : secret = j['secret'],
        uri = j['uri'],
        qrCode = j['qrCode'];
  final String secret;
  final String uri;
  final String qrCode;
}

enum DocumentStatus { PENDING, PROCESSING, INDEXED, TEXT_ONLY, FAILED }

enum DocumentSource { MAIL, FOLDER, UPLOAD }

class KeyFact {
  KeyFact.fromJson(Json j)
      : label = j['label'] ?? '',
        value = j['value'] ?? '';
  final String label;
  final String value;
}

class EInvoiceParty {
  EInvoiceParty.fromJson(Json j)
      : name = _s(j['name']),
        vatId = _s(j['vatId']),
        taxNumber = _s(j['taxNumber']),
        street = _s(j['street']),
        postcode = _s(j['postcode']),
        city = _s(j['city']),
        country = _s(j['country']);
  final String? name, vatId, taxNumber, street, postcode, city, country;
}

class EInvoiceTax {
  EInvoiceTax.fromJson(Json j)
      : category = _s(j['category']),
        rate = _d(j['rate']),
        base = _d(j['base']),
        amount = _d(j['amount']);
  final String? category;
  final double? rate, base, amount;
}

class EInvoiceLine {
  EInvoiceLine.fromJson(Json j)
      : id = _s(j['id']),
        name = _s(j['name']),
        quantity = _d(j['quantity']),
        unit = _s(j['unit']),
        netPrice = _d(j['netPrice']),
        netAmount = _d(j['netAmount']),
        taxRate = _d(j['taxRate']);
  final String? id, name, unit;
  final double? quantity, netPrice, netAmount, taxRate;
}

class EInvoice {
  EInvoice.fromJson(Json j)
      : syntax = j['syntax'] ?? 'CII',
        profile = _s(j['profile']),
        typeCode = _s(j['typeCode']),
        number = _s(j['number']),
        issueDate = _s(j['issueDate']),
        dueDate = _s(j['dueDate']),
        currency = _s(j['currency']),
        seller = j['seller'] == null ? null : EInvoiceParty.fromJson(j['seller']),
        buyer = j['buyer'] == null ? null : EInvoiceParty.fromJson(j['buyer']),
        buyerReference = _s(j['buyerReference']),
        lineTotal = _d(j['lineTotal']),
        allowanceTotal = _d(j['allowanceTotal']),
        chargeTotal = _d(j['chargeTotal']),
        netAmount = _d(j['netAmount']),
        taxAmount = _d(j['taxAmount']),
        grossAmount = _d(j['grossAmount']),
        prepaidAmount = _d(j['prepaidAmount']),
        amountDue = _d(j['amountDue']),
        iban = _s(j['iban']),
        bic = _s(j['bic']),
        paymentReference = _s(j['paymentReference']),
        paymentTerms = _s(j['paymentTerms']),
        taxes = _list(j['taxes'], EInvoiceTax.fromJson),
        lines = _list(j['lines'], EInvoiceLine.fromJson);
  final String syntax;
  final String? profile, typeCode, number, issueDate, dueDate, currency, buyerReference;
  final EInvoiceParty? seller, buyer;
  final double? lineTotal, allowanceTotal, chargeTotal, netAmount, taxAmount, grossAmount, prepaidAmount, amountDue;
  final String? iban, bic, paymentReference, paymentTerms;
  final List<EInvoiceTax> taxes;
  final List<EInvoiceLine> lines;
}

class Doc {
  Doc.fromJson(Json j)
      : id = j['id'],
        title = j['title'] ?? '',
        originalFilename = j['originalFilename'] ?? '',
        status = DocumentStatus.values.firstWhere((s) => s.name == j['status'], orElse: () => DocumentStatus.INDEXED),
        errorMessage = _s(j['errorMessage']),
        category = _s(j['category']),
        correspondent = _s(j['correspondent']),
        documentDate = _s(j['documentDate']),
        summary = _s(j['summary']),
        language = _s(j['language']),
        tags = _strings(j['tags']),
        keyFacts = _list(j['keyFacts'], KeyFact.fromJson),
        eInvoice = j['eInvoice'] == null ? null : EInvoice.fromJson(j['eInvoice']),
        pageCount = _i(j['pageCount']),
        sizeBytes = _i(j['sizeBytes']) ?? 0,
        ocrUsed = _b(j['ocrUsed']),
        hasThumbnail = _b(j['hasThumbnail']),
        thumbnailAt = _s(j['thumbnailAt']),
        source = DocumentSource.values.firstWhere((s) => s.name == j['source'], orElse: () => DocumentSource.UPLOAD),
        mailSubject = _s(j['mailSubject']),
        mailFrom = _s(j['mailFrom']),
        mailReceivedAt = _s(j['mailReceivedAt']),
        createdAt = j['createdAt'] ?? '',
        processedAt = _s(j['processedAt']),
        modifiedAt = _s(j['modifiedAt']),
        hasOriginal = _b(j['hasOriginal']),
        duplicateOf = _s(j['duplicateOf']),
        snippet = _s(j['snippet']),
        areaId = j['areaId'] ?? 'general',
        retainUntil = _s(j['retainUntil']),
        retentionLocked = _b(j['retentionLocked']),
        access = _permission(j['access']);
  final String id;
  final String title;
  final String originalFilename;
  final DocumentStatus status;
  final String? errorMessage, category, correspondent, documentDate, summary, language;
  final List<String> tags;
  final List<KeyFact> keyFacts;
  final EInvoice? eInvoice;
  final int? pageCount;
  final int sizeBytes;
  final bool ocrUsed, hasThumbnail;
  final String? thumbnailAt;
  final DocumentSource source;
  final String? mailSubject, mailFrom, mailReceivedAt;
  final String createdAt;
  final String? processedAt, modifiedAt;
  final bool hasOriginal;
  final String? duplicateOf, snippet;
  final String areaId;
  final String? retainUntil;
  final bool retentionLocked;
  final Permission access;

  bool get busy => status == DocumentStatus.PENDING || status == DocumentStatus.PROCESSING;
  bool get canEdit => access != Permission.READ;
  bool get canDelete => access == Permission.DELETE;

  /// Ändert sich mit jedem neu geschriebenen Vorschaubild – so erscheint nie ein altes aus dem Zwischenspeicher.
  String get thumbnailStamp => thumbnailAt ?? '${processedAt ?? ''}${modifiedAt ?? ''}';
}

class PageResult<T> {
  PageResult.fromJson(Json j, T Function(Json) f)
      : items = _list(j['items'], f),
        total = _i(j['total']) ?? 0,
        page = _i(j['page']) ?? 0,
        size = _i(j['size']) ?? 0;
  final List<T> items;
  final int total, page, size;
  bool get hasMore => (page + 1) * size < total;
}

class FacetCount {
  FacetCount.fromJson(Json j)
      : name = j['name'],
        count = _i(j['count']) ?? 0;
  final String name;
  final int count;
}

class Facets {
  Facets.fromJson(Json j)
      : categories = _list(j['categories'], FacetCount.fromJson),
        correspondents = _list(j['correspondents'], FacetCount.fromJson),
        tags = _list(j['tags'], FacetCount.fromJson);
  final List<FacetCount> categories, correspondents, tags;
}

enum SortOrder { relevance, newest, date }

class DocumentQuery {
  DocumentQuery({
    this.q = '',
    this.category = '',
    this.correspondent = '',
    List<String>? tags,
    this.status = '',
    this.duplicates = false,
    this.from = '',
    this.to = '',
    SortOrder? sort,
    this.area = '',
    this.retentionExpired = false,
    this.aiQuestion,
  })  : tags = tags ?? const [],
        sortChoice = sort;

  final String q, category, correspondent, status, from, to, area;
  final List<String> tags;
  final bool duplicates, retentionExpired;
  final SortOrder? sortChoice;

  /// Frage der KI-Suche – die Filter zeigen, wie sie verstanden wurde.
  final String? aiQuestion;

  SortOrder get sort => sortChoice ?? (q.isNotEmpty ? SortOrder.relevance : SortOrder.newest);

  int get activeCount =>
      [area, category, correspondent, status, from, to].where((v) => v.isNotEmpty).length +
      (duplicates ? 1 : 0) +
      (retentionExpired ? 1 : 0) +
      tags.length;

  DocumentQuery copyWith({
    String? q,
    String? category,
    String? correspondent,
    List<String>? tags,
    String? status,
    bool? duplicates,
    String? from,
    String? to,
    SortOrder? sort,
    bool clearSort = false,
    String? area,
    bool? retentionExpired,
    String? aiQuestion,
    bool clearAi = false,
  }) =>
      DocumentQuery(
        q: q ?? this.q,
        category: category ?? this.category,
        correspondent: correspondent ?? this.correspondent,
        tags: tags ?? this.tags,
        status: status ?? this.status,
        duplicates: duplicates ?? this.duplicates,
        from: from ?? this.from,
        to: to ?? this.to,
        sort: clearSort ? null : (sort ?? sortChoice),
        area: area ?? this.area,
        retentionExpired: retentionExpired ?? this.retentionExpired,
        aiQuestion: clearAi ? null : (aiQuestion ?? this.aiQuestion),
      );

  /// Ohne Filter, nur der Suchbegriff bleibt.
  DocumentQuery cleared() => DocumentQuery(q: q, sort: sortChoice);

  Map<String, dynamic> toParams() => {
        if (q.isNotEmpty) 'q': q,
        if (category.isNotEmpty) 'category': category,
        if (correspondent.isNotEmpty) 'correspondent': correspondent,
        if (tags.isNotEmpty) 'tag': tags,
        if (status.isNotEmpty) 'status': status,
        if (duplicates) 'duplicates': 'true',
        if (from.isNotEmpty) 'from': from,
        if (to.isNotEmpty) 'to': to,
        if (area.isNotEmpty) 'area': area,
        if (retentionExpired) 'retention': 'expired',
        'sort': sort.name,
      };
}

enum HistoryAction { IMPORTED, EDITED, DELETED }

class HistoryEntry {
  HistoryEntry.fromJson(Json j)
      : id = j['id'],
        at = j['at'],
        action = HistoryAction.values.firstWhere((a) => a.name == j['action'], orElse: () => HistoryAction.EDITED),
        documentId = j['documentId'],
        documentTitle = j['documentTitle'] ?? '',
        source = j['source'] == null ? null : DocumentSource.values.firstWhere((s) => s.name == j['source']),
        origin = _s(j['origin']),
        change = _s(j['change']),
        user = _s(j['user']),
        undoneAt = _s(j['undoneAt']),
        undoneBy = _s(j['undoneBy']),
        undoable = _b(j['undoable']);
  final String id, at, documentId, documentTitle;
  final HistoryAction action;
  final DocumentSource? source;
  final String? origin, change, user, undoneAt, undoneBy;
  final bool undoable;
}

class ChatMessage {
  ChatMessage(this.fromUser, this.text);
  final bool fromUser;
  final String text;
  Json toJson() => {'fromUser': fromUser, 'text': text};
}

class AskResult {
  AskResult.fromJson(Json j)
      : question = j['question'] ?? '',
        text = j['text'] ?? '',
        category = _s(j['category']),
        correspondent = _s(j['correspondent']),
        tags = _strings(j['tags']),
        from = _s(j['from']),
        to = _s(j['to']);
  final String question, text;
  final String? category, correspondent, from, to;
  final List<String> tags;
}

class DocumentUpdate {
  DocumentUpdate({
    required this.title,
    this.summary,
    this.category,
    this.correspondent,
    this.documentDate,
    required this.tags,
    this.areaId,
  });
  factory DocumentUpdate.of(Doc doc, {List<String>? tags}) => DocumentUpdate(
        title: doc.title,
        summary: doc.summary,
        category: doc.category,
        correspondent: doc.correspondent,
        documentDate: doc.documentDate,
        tags: tags ?? doc.tags,
      );
  final String title;
  final String? summary, category, correspondent, documentDate, areaId;
  final List<String> tags;
  Json toJson() => {
        'title': title,
        'summary': summary,
        'category': category,
        'correspondent': correspondent,
        'documentDate': documentDate,
        'tags': tags,
        'areaId': areaId,
      };
}

class DocShare {
  DocShare.fromJson(Json j)
      : id = j['id'],
        recipient = j['recipient'] ?? '',
        canEdit = _b(j['canEdit']),
        createdAt = j['createdAt'],
        createdBy = _s(j['createdBy']),
        expiresAt = _s(j['expiresAt']),
        expired = _b(j['expired']),
        lastAccessAt = _s(j['lastAccessAt']),
        accessCount = _i(j['accessCount']) ?? 0,
        token = j['token'];
  final String id, recipient, createdAt, token;
  final bool canEdit, expired;
  final String? createdBy, expiresAt, lastAccessAt;
  final int accessCount;
}

class DocVersion {
  DocVersion.fromJson(Json j)
      : number = _i(j['number']) ?? 0,
        kind = j['kind'] ?? 'EDITED',
        restoredFrom = _i(j['restoredFrom']),
        createdAt = _s(j['createdAt']),
        createdBy = _s(j['createdBy']),
        sizeBytes = _i(j['sizeBytes']),
        pageCount = _i(j['pageCount']),
        current = _b(j['current']);
  final int number;
  final String kind;
  final int? restoredFrom, sizeBytes, pageCount;
  final String? createdAt, createdBy;
  final bool current;
}

class AreaMember {
  AreaMember(this.userId, this.access);
  AreaMember.fromJson(Json j)
      : userId = j['userId'],
        access = _permission(j['access']);
  final String userId;
  final Permission access;
  Json toJson() => {'userId': userId, 'access': access.name};
}

class Area {
  Area.fromJson(Json j)
      : id = j['id'],
        name = _s(j['name']),
        everyone = _b(j['everyone']),
        everyoneAccess = _permission(j['everyoneAccess']),
        memberIds = _strings(j['memberIds']),
        members = _list(j['members'], AreaMember.fromJson),
        documentCount = _i(j['documentCount']) ?? 0,
        myAccess = _permission(j['myAccess']);
  final String id;
  final String? name;
  final bool everyone;
  final Permission everyoneAccess;
  final List<String> memberIds;
  final List<AreaMember> members;
  final int documentCount;
  final Permission myAccess;
}

class UploadResult {
  UploadResult.fromJson(Json j)
      : filename = j['filename'] ?? '',
        outcome = j['outcome'] ?? 'REJECTED',
        documentId = _s(j['documentId']),
        message = _s(j['message']);
  final String filename, outcome;
  final String? documentId, message;
}

class BackupNotice {
  BackupNotice.fromJson(Json j)
      : lastBackupAt = _s(j['lastBackupAt']),
        overdue = _b(j['overdue']),
        failure = _s(j['failure']);
  final String? lastBackupAt, failure;
  final bool overdue;
}

class LicenseStatus {
  LicenseStatus.fromJson(Json j)
      : usage = _s(j['usage']),
        state = j['state'] ?? 'UNSET',
        licensee = _s(j['licensee']),
        validUntil = _s(j['validUntil']),
        licenseId = _s(j['licenseId']),
        codeStored = _b(j['codeStored']);
  final String? usage, licensee, validUntil, licenseId;
  final String state;
  final bool codeStored;
}

class SystemInfo {
  SystemInfo.fromJson(Json j)
      : aiEnabled = _b(j['aiEnabled']),
        builtinOcr = _b(j['builtinOcr']),
        ocrAvailable = _b(j['ocrAvailable']),
        aiModel = j['aiModel'] ?? '',
        documents = _i(j['documents']) ?? 0,
        processing = _i(j['processing']) ?? 0,
        failed = _i(j['failed']) ?? 0,
        unanalyzed = _i(j['unanalyzed']) ?? 0,
        duplicates = _i(j['duplicates']) ?? 0,
        estimatedSecondsRemaining = _i(j['estimatedSecondsRemaining']),
        retentionExpired = _i(j['retentionExpired']) ?? 0,
        failingMailboxes = _strings(j['failingMailboxes']),
        backup = j['backup'] == null ? null : BackupNotice.fromJson(j['backup']),
        license = LicenseStatus.fromJson(j['license'] ?? const {});
  final bool aiEnabled, builtinOcr, ocrAvailable;
  final String aiModel;
  final int documents, processing, failed, unanalyzed, duplicates, retentionExpired;
  final int? estimatedSecondsRemaining;
  final List<String> failingMailboxes;
  final BackupNotice? backup;
  final LicenseStatus license;
}

class CalendarEntry {
  CalendarEntry.fromJson(Json j)
      : documentId = j['documentId'],
        documentTitle = j['documentTitle'] ?? '',
        date = j['date'],
        time = j['time'] ?? '',
        title = j['title'],
        location = j['location'] ?? '';
  final String documentId, documentTitle, date, time, title, location;
}

class Reminder {
  Reminder.fromJson(Json j)
      : id = j['id'],
        documentId = j['documentId'],
        documentTitle = j['documentTitle'] ?? '',
        dueDate = j['dueDate'],
        note = _s(j['note']),
        assigneeId = _s(j['assigneeId']),
        assigneeName = _s(j['assigneeName']),
        done = j['status'] == 'DONE',
        source = j['source'] ?? 'USER',
        doneBy = _s(j['doneBy']),
        repeatMonths = _i(j['repeatMonths']);
  final String id, documentId, documentTitle, dueDate, source;
  final String? note, assigneeId, assigneeName, doneBy;
  final bool done;
  final int? repeatMonths;
}

class ReminderSuggestion {
  ReminderSuggestion.fromJson(Json j)
      : documentId = j['documentId'],
        documentTitle = j['documentTitle'] ?? '',
        date = j['date'],
        label = j['label'] ?? '';
  final String documentId, documentTitle, date, label;
}

class RemindersOverview {
  RemindersOverview.fromJson(Json j)
      : due = _list(j['due'], Reminder.fromJson),
        upcoming = _list(j['upcoming'], Reminder.fromJson),
        suggestions = _list(j['suggestions'], ReminderSuggestion.fromJson);
  final List<Reminder> due, upcoming;
  final List<ReminderSuggestion> suggestions;
}

class DocumentReminders {
  DocumentReminders.fromJson(Json j)
      : reminders = _list(j['reminders'], Reminder.fromJson),
        suggestions = _list(j['suggestions'], ReminderSuggestion.fromJson);
  final List<Reminder> reminders;
  final List<ReminderSuggestion> suggestions;
}

class Person {
  Person(this.id, this.username);
  Person.fromJson(Json j)
      : id = j['id'],
        username = j['username'];
  final String id, username;
}

class Contract {
  Contract.fromJson(Json j)
      : documentId = j['documentId'],
        documentTitle = j['documentTitle'] ?? '',
        partner = _s(j['partner']),
        startDate = _s(j['startDate']),
        endDate = _s(j['endDate']),
        noticeMonths = _i(j['noticeMonths']),
        renewalMonths = _i(j['renewalMonths']),
        amount = _s(j['amount']),
        reminderDays = _i(j['reminderDays']) ?? 14,
        cancelled = _b(j['cancelled']),
        noticeDeadline = _s(j['noticeDeadline']),
        keyDate = _s(j['keyDate']),
        status = j['status'] ?? 'ACTIVE',
        assigneeId = _s(j['assigneeId']);
  final String documentId, documentTitle, status;
  final String? partner, startDate, endDate, amount, noticeDeadline, keyDate, assigneeId;
  final int? noticeMonths, renewalMonths;
  final int reminderDays;
  final bool cancelled;
}

class TestResult {
  TestResult.fromJson(Json j)
      : ok = _b(j['ok']),
        message = j['message'] ?? '';
  final bool ok;
  final String message;
}
