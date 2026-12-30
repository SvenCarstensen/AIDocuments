import 'package:aidocuments/core/format.dart';
import 'package:aidocuments/core/i18n.dart';
import 'package:aidocuments/core/models.dart';
import 'package:aidocuments/screens/calendar_screen.dart';
import 'package:aidocuments/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    await I18n.instance.init();
  });

  testWidgets('Appointment scan waits for confirmation, refreshes the calendar and stops polling', (tester) async {
    final calls = <String>[];
    var refreshes = 0;
    Future<Json> request(String method) async {
      calls.add(method);
      final state = calls.length == 1
          ? 'IDLE'
          : method == 'POST'
          ? 'RUNNING'
          : 'COMPLETED';
      return {
        'enabled': true,
        'state': state,
        'total': 1,
        'processed': state == 'COMPLETED' ? 1 : 0,
        'added': state == 'COMPLETED' ? 1 : 0,
        'failed': 0,
        'skipped': 0,
      };
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppointmentScanDialog(request: request, onAdded: () => refreshes++),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, ['GET']);
    expect(find.text(t('calendar.scanHint')), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, t('calendar.scan')));
    await tester.pumpAndSettle();
    expect(calls, ['GET', 'POST']);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text(t('calendar.scanDone')), findsOneWidget);
    expect(refreshes, 1);
    await tester.pump(const Duration(seconds: 5));
    expect(calls, ['GET', 'POST', 'GET']);
  });

  testWidgets('cancel sends DELETE, STOPPING shows determinate progress, dispose stops polling', (tester) async {
    final calls = <String>[];
    Future<Map<String, dynamic>> request(String method) async {
      calls.add(method);
      return {
        'enabled': true,
        'state': method == 'DELETE' ? 'STOPPING' : 'RUNNING',
        'total': 4,
        'processed': 2,
        'added': 1,
        'failed': 0,
        'skipped': 1,
      };
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog(
                context: context,
                builder: (_) => AppointmentScanDialog(request: request, onAdded: () {}),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(calls, ['GET']);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, 0.5);

    await tester.tap(find.text(t('common.cancel')));
    await tester.pumpAndSettle();
    expect(calls, ['GET', 'DELETE']);
    expect(find.text(t('calendar.scanStopping')), findsOneWidget);

    await tester.tap(find.text(t('common.close')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(calls, ['GET', 'DELETE']);
  });

  testWidgets('Calendar filters entries', (tester) async {
    final now = DateTime.now();
    final first = DateTime(now.year, now.month, 1);
    final last = DateTime(now.year, now.month + 1, 0);
    final currentMonth = isoDate(now).substring(0, 7);
    final nextMonth = isoDate(DateTime(now.year, now.month + 1, 1)).substring(0, 7);
    final requested = <String>[];
    Future<List<CalendarEntry>> load(String month) async {
      requested.add(month);
      if (month != currentMonth) return [];
      return [
        CalendarEntry.fromJson({
          'documentId': '1',
          'documentTitle': 'Doc One',
          'date': isoDate(first),
          'title': 'First Day Event',
          'time': '09:00',
          'location': 'Room A',
        }),
        CalendarEntry.fromJson({
          'documentId': '2',
          'documentTitle': 'Doc Two',
          'date': isoDate(last),
          'title': 'Last Day Event',
          'time': '10:00',
          'location': 'Room B',
        }),
      ];
    }

    tester.view.physicalSize = const Size(380, 1050);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: CalendarScreen(load: load),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('${last.day}'), findsWidgets);
    expect(find.text('First Day Event'), findsOneWidget);
    expect(find.text('Last Day Event'), findsOneWidget);
    expect(find.textContaining('09:00'), findsOneWidget);
    expect(find.textContaining('10:00'), findsOneWidget);
    expect(find.textContaining('Room A'), findsOneWidget);
    expect(find.textContaining('Room B'), findsOneWidget);
    await tester.tap(find.text('${last.day}').first);
    await tester.pumpAndSettle();
    expect(find.text('First Day Event'), findsNothing);
    expect(find.textContaining('09:00'), findsNothing);
    expect(find.textContaining('Room A'), findsNothing);
    expect(find.text('Last Day Event'), findsOneWidget);
    expect(find.textContaining('10:00'), findsOneWidget);
    expect(find.textContaining('Room B'), findsOneWidget);
    await tester.tap(find.text('${last.day}').first);
    await tester.pumpAndSettle();
    expect(find.text('First Day Event'), findsOneWidget);
    expect(find.text('Last Day Event'), findsOneWidget);
    expect(find.textContaining('09:00'), findsOneWidget);
    expect(find.textContaining('Room A'), findsOneWidget);
    await tester.tap(find.byTooltip(t('calendar.next')));
    await tester.pumpAndSettle();
    expect(requested.last, nextMonth);
    expect(find.text(t('calendar.empty')), findsOneWidget);
    await tester.tap(find.text(t('calendar.today')));
    await tester.pumpAndSettle();
    expect(requested.last, currentMonth);
    expect(find.text('First Day Event'), findsOneWidget);
    expect(find.text('Last Day Event'), findsOneWidget);
    expect(find.textContaining('09:00'), findsOneWidget);
    expect(find.textContaining('10:00'), findsOneWidget);
    expect(find.textContaining('Room A'), findsOneWidget);
    expect(find.textContaining('Room B'), findsOneWidget);
  });
}
