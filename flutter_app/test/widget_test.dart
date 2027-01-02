import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:preston_guest_scout/config/oauth_defaults.dart';
import 'package:preston_guest_scout/main.dart';
import 'package:preston_guest_scout/models/models.dart';
import 'package:preston_guest_scout/screens/autocheck_screen.dart';
import 'package:preston_guest_scout/screens/calculator_screen.dart';
import 'package:preston_guest_scout/screens/guest_list_screen.dart';
import 'package:preston_guest_scout/screens/guest_matches_screen.dart';
import 'package:preston_guest_scout/screens/home_intake_screen.dart';
import 'package:preston_guest_scout/screens/inventory_search_screen.dart';
import 'package:preston_guest_scout/screens/match_detail_screen.dart';
import 'package:preston_guest_scout/screens/read_only_shared_list_screen.dart';
import 'package:preston_guest_scout/screens/vin_recall_screen.dart';
import 'package:preston_guest_scout/screens/window_sticker_screen.dart';
import 'package:preston_guest_scout/services/api_service.dart';
import 'package:preston_guest_scout/services/autocheck_service.dart';
import 'package:preston_guest_scout/services/biometric_auth_service.dart';
import 'package:preston_guest_scout/services/calendar_service.dart';
import 'package:preston_guest_scout/services/document_equivalent_service.dart';
import 'package:preston_guest_scout/services/document_picker_service.dart';
import 'package:preston_guest_scout/services/google_drive_sync_service.dart';
import 'package:preston_guest_scout/services/google_pkce_loopback.dart';
import 'package:preston_guest_scout/services/local_engine.dart';
import 'package:preston_guest_scout/services/match_notification_service.dart';
import 'package:preston_guest_scout/services/natural_language_parser.dart';
import 'package:preston_guest_scout/services/nhtsa_recall_service.dart';
import 'package:preston_guest_scout/services/payment_calculator_service.dart';
import 'package:preston_guest_scout/services/read_only_share_service.dart';
import 'package:preston_guest_scout/services/third_party_dealer_service.dart';
import 'package:preston_guest_scout/services/window_sticker_service.dart';
import 'package:preston_guest_scout/theme/app_theme.dart';
import 'package:preston_guest_scout/widgets/calendar_events_dialog.dart';
import 'package:preston_guest_scout/widgets/google_account_sync_dialog.dart';
import 'package:preston_guest_scout/widgets/match_notifications_dialog.dart';
import 'package:preston_guest_scout/widgets/settings_and_chromebook_dialog.dart';
import 'package:preston_guest_scout/widgets/share_read_only_link_dialog.dart';

void main() {
  test('GuestProfile targetVehicleLabel formats year range, make, model, and trim', () {
    const guest = GuestProfile(
      id: 'g-1',
      name: 'Rhonda Vanvorst',
      condition: 'Pre-Owned',
      minYear: 2022,
      maxYear: 2024,
      make: 'Lincoln',
      model: 'Nautilus',
      trim: 'Reserve',
      createdAt: '2026-11-14T12:00:00Z',
    );
    expect(guest.targetVehicleLabel, 'Pre-Owned 2022–2024 Lincoln Nautilus Reserve');
    expect(guest.initials, 'RV');
  });

  test('LocalScoutEngine normalizes Ford under \$60K and preserves all Millsboro matches without 25-cap', () {
    final fromNotes = LocalScoutEngine.normalizeSpecsForTest({
      'notes': 'Ford under \$60K',
    });
    expect(fromNotes['make'], 'Ford');
    expect(fromNotes['maxPrice'], 60000.0);

    final fromShorthand = LocalScoutEngine.normalizeSpecsForTest({
      'make': 'Ford',
      'maxPrice': 60,
    });
    expect(fromShorthand['maxPrice'], 60000.0);

    const guest = GuestProfile(
      id: 'g-ford',
      name: 'Test Ford Guest',
      make: 'Ford',
      maxPrice: 60000,
      createdAt: '2026-11-16T00:00:00Z',
    );

    final candidates = List.generate(120, (i) {
      final isMillsboro = i >= 80;
      return <String, dynamic>{
        'vin': '1FTFW1E50TFA${i.toString().padLeft(5, '0')}',
        'title': '2026 Ford F-150 XLT',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 48500.0 + i * 50,
        'msrp': 52000.0,
        'location': isMillsboro
            ? 'Boulevard Ford Lewes (Millsboro, DE)'
            : 'Preston Ford Hurlock, MD',
        'dealerCity': isMillsboro ? 'Millsboro' : 'Hurlock',
        'dealerState': isMillsboro ? 'DE' : 'MD',
        'mileage': 12,
        'drivetrain': '4WD',
        'highlights': ['Apple CarPlay', 'Backup Camera', 'Tow Hitch'],
        'commentsSummary': 'Available now.',
      };
    });

    final matches = LocalScoutEngine.evaluateAllForTest(guest, candidates);
    expect(matches.length, 120);
    final millsboroMatches = matches.where((m) =>
        ((m['vehicle'] as Map)['location'] as String).contains('Millsboro'));
    expect(millsboroMatches.length, 40);
  });

  testWidgets('MatchDetailScreen displays Price, Location, Date Found, and Matched Features',
      (WidgetTester tester) async {
    const guest = GuestProfile(
      id: 'g-1',
      name: 'Rhonda Vanvorst',
      condition: 'Pre-Owned',
      make: 'Lincoln',
      model: 'Nautilus',
      createdAt: '2026-11-14T12:00:00Z',
    );

    const match = VehicleMatch(
      id: 'm-1',
      guestId: 'g-1',
      vin: '2LMPJ8KP3LBL00851',
      stockNumber: 'GLM26149A',
      title: '2020 Lincoln Nautilus Reserve',
      price: 19500,
      location: 'Boulevard Ford of Millsboro',
      foundAt: '2026-11-14T15:30:00Z',
      searchSlot: '7:30 AM Daily Search',
      lastSeenAt: '2026-11-14T15:30:00Z',
      matchedFeatures: [
        'AWD Drivetrain',
        'Reserve Trim Package',
        'Apple CarPlay & Navigation',
      ],
      agentSummary: 'Verified match at Boulevard Ford of Millsboro.',
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: MatchDetailScreen(match: match, guest: guest),
      ),
    );

    expect(find.text('\$19,500'), findsOneWidget);
    expect(find.text('Boulevard Ford of Millsboro'), findsOneWidget);
    expect(find.textContaining('7:30 AM Daily Search'), findsOneWidget);
    expect(find.text('AWD Drivetrain'), findsOneWidget);
    expect(find.text('Reserve Trim Package'), findsOneWidget);
    expect(find.text('Apple CarPlay & Navigation'), findsOneWidget);
  });

  test('Multi-device Google Drive sync merges guests, matches, and delete tombstones cleanly', () {
    final deviceA = <String, dynamic>{
      'schemaVersion': 2,
      'guests': [
        {
          'id': 'guest-a',
          'name': 'Alex Chromebook',
          'make': 'Ford',
          'maxPrice': 60000.0,
          'createdAt': '2026-11-16T08:00:00Z',
          'updatedAt': '2026-11-16T08:00:00Z',
        },
        {
          'id': 'guest-deleted-later',
          'name': 'Old Guest',
          'make': 'Mazda',
          'createdAt': '2026-11-16T07:00:00Z',
          'updatedAt': '2026-11-16T07:00:00Z',
        },
      ],
      'deletedGuestIds': <String, String>{},
      'matches': [
        {
          'id': 'm-a1',
          'guestId': 'guest-a',
          'vin': '1FTFW1E50TFA00001',
          'title': '2026 Ford F-150 XLT',
          'price': 51900.0,
          'location': 'Boulevard Ford of Millsboro',
          'foundAt': '2026-11-16T08:05:00Z',
          'lastSeenAt': '2026-11-16T08:05:00Z',
        },
      ],
    };

    final deviceB = <String, dynamic>{
      'schemaVersion': 2,
      'guests': [
        {
          'id': 'guest-b',
          'name': 'Brianna Android',
          'make': 'Lincoln',
          'model': 'Nautilus',
          'createdAt': '2026-11-16T09:00:00Z',
          'updatedAt': '2026-11-16T09:00:00Z',
        },
      ],
      'deletedGuestIds': <String, String>{
        'guest-deleted-later': '2026-11-16T09:10:00Z',
      },
      'matches': [
        {
          'id': 'm-a1-updated',
          'guestId': 'guest-a',
          'vin': '1FTFW1E50TFA00001',
          'title': '2026 Ford F-150 XLT',
          'price': 49995.0,
          'location': 'Boulevard Ford of Millsboro',
          'foundAt': '2026-11-16T09:15:00Z',
          'lastSeenAt': '2026-11-16T09:15:00Z',
        },
        {
          'id': 'm-b1',
          'guestId': 'guest-b',
          'vin': '2LMPJ8KP3LBL00999',
          'title': '2024 Lincoln Nautilus Reserve',
          'price': 46500.0,
          'location': 'Boulevard Lincoln Lewes',
          'foundAt': '2026-11-16T09:05:00Z',
          'lastSeenAt': '2026-11-16T09:05:00Z',
        },
      ],
    };

    final merged = LocalScoutEngine.simulateMultiDeviceCloudMergeForTest(
      deviceASnapshot: deviceA,
      deviceBSnapshot: deviceB,
    );

    final guests = merged['guests'] as List<dynamic>;
    final guestIds = guests.map((g) => (g as Map)['id']).toSet();
    expect(guestIds, {'guest-a', 'guest-b'});
    expect(guestIds.contains('guest-deleted-later'), isFalse);

    final matches = merged['matches'] as List<dynamic>;
    expect(matches.length, 2);
    final fordMatch = matches.firstWhere(
      (m) => (m as Map)['vin'] == '1FTFW1E50TFA00001',
    ) as Map;
    // Price updated from newer scan on Device B, while original earliest foundAt from Device A is preserved!
    expect(fordMatch['price'], 49995.0);
    expect(fordMatch['foundAt'], '2026-11-16T08:05:00Z');
  });

  test('Guest with multiple vehicle makes/models evaluates each target independently and syncs across devices', () {
    final multiGuest = GuestProfile.fromJson({
      'id': 'guest-multi',
      'name': 'Jordan Taylor',
      'createdAt': '2026-11-16T10:00:00Z',
      'vehicleTargets': [
        {
          'id': 'vt-expedition',
          'condition': 'New',
          'minYear': 2025,
          'maxYear': 2026,
          'make': 'Ford',
          'model': 'Expedition',
          'maxPrice': 78000,
          'drivetrain': '4WD',
          'features': ['3rd Row Seating'],
        },
        {
          'id': 'vt-navigator',
          'condition': 'Pre-Owned',
          'minYear': 2022,
          'maxYear': 2024,
          'make': 'Lincoln',
          'model': 'Navigator',
          'maxPrice': 62000,
          'drivetrain': '4WD',
          'features': ['Leather Seats'],
        },
      ],
    });

    expect(multiGuest.effectiveTargets.length, 2);
    expect(multiGuest.targetVehicleLabel, contains('Ford Expedition'));
    expect(multiGuest.targetVehicleLabel, contains('Lincoln Navigator'));
    expect(multiGuest.allSearchableSpecsText.contains('navigator'), isTrue);

    final sampleInventory = <Map<String, dynamic>>[
      {
        'vin': '1FMJU1J80TEA00011',
        'title': '2026 Ford Expedition XLT 4WD',
        'year': 2026,
        'make': 'Ford',
        'model': 'Expedition',
        'trim': 'XLT',
        'condition': 'New',
        'price': 72900.0,
        'location': 'Boulevard Ford of Millsboro',
        'mileage': 8,
        'drivetrain': '4WD',
        'highlights': ['3rd Row Seating', 'Apple CarPlay'],
        'commentsSummary': 'New Expedition 4WD in stock.',
      },
      {
        'vin': '5LMJJ2LG4PEL00022',
        'title': '2023 Lincoln Navigator Reserve 4WD',
        'year': 2023,
        'make': 'Lincoln',
        'model': 'Navigator',
        'trim': 'Reserve',
        'condition': 'Pre-Owned',
        'price': 58900.0,
        'location': 'Boulevard Lincoln Lewes',
        'mileage': 24500,
        'drivetrain': '4WD',
        'highlights': ['Leather Seats', 'Panoramic Vista Roof'],
        'commentsSummary': 'Clean 1-owner Lincoln Navigator.',
      },
      {
        'vin': '5LMJJ2LG4PEL99999',
        'title': '2024 Lincoln Navigator Black Label 4WD',
        'year': 2024,
        'make': 'Lincoln',
        'model': 'Navigator',
        'trim': 'Black Label',
        'condition': 'Pre-Owned',
        'price': 84000.0, // Exceeds Navigator $62K cap (even though Expedition cap is $78K!)
        'location': 'Boulevard Lincoln Lewes',
        'mileage': 9000,
        'drivetrain': '4WD',
        'highlights': ['Leather Seats'],
        'commentsSummary': 'Above Navigator budget.',
      },
    ];

    final matched = LocalScoutEngine.evaluateMultiTargetGuestForTest(
      multiGuest,
      sampleInventory,
    );
    expect(matched.length, 2);

    final matchedVins =
        matched.map((m) => (m['vehicle'] as Map)['vin']).toSet();
    expect(matchedVins, {'1FMJU1J80TEA00011', '5LMJJ2LG4PEL00022'});

    final navMatch = matched.firstWhere(
      (m) => (m['vehicle'] as Map)['vin'] == '5LMJJ2LG4PEL00022',
    );
    expect(navMatch['targetId'], 'vt-navigator');
    expect(navMatch['targetLabel'], contains('Lincoln Navigator'));

    // Verify cloud sync updates single-vehicle guest on Device A to 2-vehicle guest added on Device B
    final merged = LocalScoutEngine.simulateMultiDeviceCloudMergeForTest(
      deviceASnapshot: {
        'schemaVersion': 2,
        'guests': [
          {
            'id': 'guest-multi',
            'name': 'Jordan Taylor',
            'make': 'Ford',
            'model': 'Expedition',
            'createdAt': '2026-11-16T10:00:00Z',
            'updatedAt': '2026-11-16T10:00:00Z',
          },
        ],
        'matches': [],
      },
      deviceBSnapshot: {
        'schemaVersion': 2,
        'guests': [
          {
            'id': 'guest-multi',
            'name': 'Jordan Taylor',
            'make': 'Ford',
            'model': 'Expedition',
            'createdAt': '2026-11-16T10:00:00Z',
            'updatedAt': '2026-11-16T11:30:00Z',
            'vehicleTargets': multiGuest.effectiveTargets
                .map((t) => t.toJson())
                .toList(),
          },
        ],
        'matches': [],
      },
    );

    final syncedGuest = GuestProfile.fromJson(
      Map<String, dynamic>.from((merged['guests'] as List).first as Map),
    );
    expect(syncedGuest.effectiveTargets.length, 2);
  });

  testWidgets(
      'GoogleDriveSyncService handles unregistered Android OAuth without falsely reporting Google Sign-In was canceled',
      (WidgetTester tester) async {
    const authChannel = MethodChannel('com.prestonmotor.scout/google_auth');
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return '{}';
        return true;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      authChannel,
      (call) async {
        if (call.method == 'getSigningInfo') {
          return <String, dynamic>{
            'packageName': 'com.prestonmotor.preston_guest_scout',
            'sha1': 'D3:F4:84:4D:1F:42:5F:3A:89:F7:DE:13:A3:31:89:05:00:93:BC:8C',
            'savedEmail': '',
          };
        }
        if (call.method == 'silentSignIn') {
          return <String, dynamic>{'signedIn': false};
        }
        if (call.method == 'signInWithGoogle') {
          return <String, dynamic>{
            'signedIn': false,
            'needsOAuthClientSetup': true,
            'selectedEmail': 'sales@prestonmotor.com',
            'packageName': 'com.prestonmotor.preston_guest_scout',
            'sha1': 'D3:F4:84:4D:1F:42:5F:3A:89:F7:DE:13:A3:31:89:05:00:93:BC:8C',
          };
        }
        return null;
      },
    );

    final svc = GoogleDriveSyncService.instance;
    final ok = await svc.signInWithGoogle();
    expect(ok, isFalse);
    expect(svc.pendingSelectedEmail, 'sales@prestonmotor.com');
    expect(svc.needsOAuthSetup, isTrue);
    expect(svc.lastError ?? '', isNot(contains('Google Sign-In was canceled')));
    expect(svc.lastError ?? '', contains('sales@prestonmotor.com'));
    LocalScoutEngine.resetForTest();
  });

  test('Client notes sort newest-first and union-merge across devices without loss', () {
    final guest = GuestProfile.fromJson({
      'id': 'guest-notes-1',
      'name': 'Rhonda Vanvorst',
      'make': 'Lincoln',
      'model': 'Nautilus',
      'createdAt': '2026-11-14T12:00:00Z',
      'clientNotes': [
        {
          'id': 'note-older',
          'text': 'Prefers white or silver exterior.',
          'createdAt': '2026-11-15T09:00:00Z',
        },
        {
          'id': 'note-newer',
          'text': 'Called Tuesday — ready to test drive this weekend.',
          'createdAt': '2026-11-16T14:30:00Z',
        },
      ],
    });

    expect(guest.clientNotes.length, 2);
    expect(guest.latestClientNote?.id, 'note-newer');
    expect(
      guest.latestClientNote?.text,
      'Called Tuesday — ready to test drive this weekend.',
    );

    final merged = LocalScoutEngine.simulateMultiDeviceCloudMergeForTest(
      deviceASnapshot: {
        'schemaVersion': 2,
        'guests': [
          {
            'id': 'guest-notes-1',
            'name': 'Rhonda Vanvorst',
            'make': 'Lincoln',
            'model': 'Nautilus',
            'createdAt': '2026-11-14T12:00:00Z',
            'updatedAt': '2026-11-16T10:00:00Z',
            'clientNotes': [
              {
                'id': 'note-chromebook',
                'text': 'Added on Googlebook: trading in 2019 Edge.',
                'createdAt': '2026-11-16T10:00:00Z',
              },
            ],
          },
        ],
        'matches': [],
      },
      deviceBSnapshot: {
        'schemaVersion': 2,
        'guests': [
          {
            'id': 'guest-notes-1',
            'name': 'Rhonda Vanvorst',
            'make': 'Lincoln',
            'model': 'Nautilus',
            'createdAt': '2026-11-14T12:00:00Z',
            'updatedAt': '2026-11-16T11:15:00Z',
            'clientNotes': [
              {
                'id': 'note-phone',
                'text': 'Added on Android phone: pre-approved financing.',
                'createdAt': '2026-11-16T11:15:00Z',
              },
            ],
          },
        ],
        'matches': [],
      },
    );

    final syncedGuest = GuestProfile.fromJson(
      Map<String, dynamic>.from((merged['guests'] as List).first as Map),
    );
    expect(syncedGuest.clientNotes.length, 2);
    expect(syncedGuest.latestClientNote?.id, 'note-phone');
    expect(
      syncedGuest.clientNotes.map((n) => n.id).toList(),
      ['note-phone', 'note-chromebook'],
    );
  });

  testWidgets(
      'GuestMatchesScreen renders Client Notes dropdown above Target Vehicles, shows most recent note without opening dropdown, and displays saved notes with date inside dropdown',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');

    String persistedJson = jsonEncode({
      'guests': [
        {
          'id': 'guest-rhonda-test',
          'name': 'Rhonda Vanvorst',
          'condition': 'Pre-Owned',
          'minYear': 2022,
          'maxYear': 2024,
          'make': 'Lincoln',
          'model': 'Nautilus',
          'createdAt': '2026-11-14T12:00:00Z',
          'updatedAt': '2026-11-15T10:00:00Z',
          'clientNotes': [
            {
              'id': 'note-initial-1',
              'text': 'Initial note: prefers panoramic roof.',
              'createdAt': '2026-11-15T10:00:00Z',
            },
          ],
        },
      ],
      'matches': [],
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedJson;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['json'] is String) {
            persistedJson = args['json'] as String;
          }
          return true;
        }
        return true;
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: 'guest-rhonda-test',
          onDataChanged: () {},
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dropdownToggle =
        find.byKey(const ValueKey('client_notes_dropdown_toggle'));
    final targetSectionHeader =
        find.textContaining('Target Vehicles for Rhonda Vanvorst');

    expect(dropdownToggle, findsOneWidget);
    expect(targetSectionHeader, findsOneWidget);

    // 1. Dropdown is placed directly ABOVE the Target Vehicle section
    expect(
      tester.getTopLeft(dropdownToggle).dy,
      lessThan(tester.getTopLeft(targetSectionHeader).dy),
    );

    // 2. Most recent note is visible WITHOUT selecting/opening the dropdown
    expect(
      find.byKey(const ValueKey('client_notes_dropdown_list')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('most_recent_client_note_preview')),
      findsOneWidget,
    );
    expect(
      find.text('Initial note: prefers panoramic roof.'),
      findsOneWidget,
    );

    // 3. Enter and save a new note — updates visible most recent note immediately
    await tester.enterText(
      find.byKey(const ValueKey('new_client_note_input')),
      'Spoke on phone — coming in Saturday at 11 AM.',
    );
    await tester.tap(find.byKey(const ValueKey('save_client_note_button')));
    await tester.pumpAndSettle();

    // Dropdown is still closed, yet the new note is visible as the Most Recent Note
    expect(
      find.byKey(const ValueKey('client_notes_dropdown_list')),
      findsNothing,
    );
    expect(
      find.text('Spoke on phone — coming in Saturday at 11 AM.'),
      findsOneWidget,
    );

    // 4. Open dropdown — both saved notes are displayed inside the dropdown with the date added
    await tester.tap(dropdownToggle);
    await tester.pumpAndSettle();

    final dropdownList =
        find.byKey(const ValueKey('client_notes_dropdown_list'));
    expect(dropdownList, findsOneWidget);
    expect(
      find.descendant(
        of: dropdownList,
        matching: find.text('Spoke on phone — coming in Saturday at 11 AM.'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: dropdownList,
        matching: find.text('Initial note: prefers panoramic roof.'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: dropdownList,
        matching: find.textContaining('Added '),
      ),
      findsNWidgets(2),
    );

    LocalScoutEngine.resetForTest();
  });

  test('MatchAlertNotification formats exact Client Name - Match Found - Model message', () {
    expect(
      MatchAlertNotification.formatMessage(
        clientName: 'Rhonda Vanvorst',
        make: 'Lincoln',
        model: 'Nautilus',
        title: '2023 Lincoln Nautilus Reserve AWD',
      ),
      'Rhonda Vanvorst - Match Found - Lincoln Nautilus',
    );

    expect(
      MatchAlertNotification.formatMessage(
        clientName: 'Marcus Vance',
        make: 'Ford',
        model: 'Ford F-250',
      ),
      'Marcus Vance - Match Found - Ford F-250',
    );

    expect(
      MatchAlertNotification.formatMessage(
        clientName: 'Devon Brooks',
        title: 'New 2026 Bronco Sport Big Bend',
      ),
      'Devon Brooks - Match Found - Bronco Sport Big Bend',
    );
  });

  testWidgets(
      'Post-initial-search new matches send OS notification saying Client Name - Match Found - Model while initial search sends 0 notifications',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    const notifChannel = MethodChannel('com.prestonmotor.scout/notifications');

    String persistedStore = '{"guests":[],"matches":[],"notifications":[]}';
    final dispatchedOsNotifications = <Map<String, dynamic>>[];

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      notifChannel,
      (call) async {
        if (call.method == 'requestNotificationPermission' ||
            call.method == 'areNotificationsEnabled') {
          return true;
        }
        if (call.method == 'showMatchNotification') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          dispatchedOsNotifications.add(args);
          return true;
        }
        return null;
      },
    );

    final initialInventory = <Map<String, dynamic>>[
      {
        'vin': '1FA6P8CF0R5100001',
        'title': '2025 Ford Mustang GT Fastback',
        'year': 2025,
        'make': 'Ford',
        'model': 'Mustang',
        'trim': 'GT',
        'condition': 'New',
        'price': 46900.0,
        'location': 'Boulevard Ford of Millsboro',
        'mileage': 12,
        'drivetrain': 'RWD',
        'highlights': ['Apple CarPlay', 'Backup Camera'],
      },
    ];

    // 1. Initial Search when creating a new client: finds 1 match, MUST send 0 notifications!
    final created = await LocalScoutEngine.createGuest(
      name: 'Alex Carter',
      phone: '302-555-0142',
      make: 'Ford',
      model: 'Mustang',
      maxPrice: 55000,
      mockCandidatesOverride: initialInventory,
    );
    expect(created.matchesFound, 1);
    expect(created.guest.initialSearchCompleted, isTrue);
    expect(created.guest.seenMatchVins, contains('1FA6P8CF0R5100001'));
    expect(dispatchedOsNotifications, isEmpty);
    expect(MatchNotificationService.instance.notifications, isEmpty);

    // 2. Adding a second vehicle target to the client: its initial search MUST ALSO send 0 notifications!
    final addedTarget = await LocalScoutEngine.addVehicleTargetToGuest(
      guestId: created.guest.id,
      make: 'Ford',
      model: 'Explorer',
      maxPrice: 52000,
      mockCandidatesOverride: [
        {
          'vin': '1FMSK8DH0RGA20002',
          'title': '2025 Ford Explorer XLT 4WD',
          'year': 2025,
          'make': 'Ford',
          'model': 'Explorer',
          'trim': 'XLT',
          'condition': 'New',
          'price': 44500.0,
          'location': 'Preston Ford of Hurlock',
          'mileage': 9,
          'drivetrain': '4WD',
          'highlights': ['3rd Row Seating'],
        },
      ],
    );
    expect(addedTarget.matches.length, 2);
    expect(dispatchedOsNotifications, isEmpty);

    // 3. Subsequent search (e.g. 7:30 AM / 2:00 PM / Search Now) finds a NEW Mustang VIN:
    // MUST send a full Android notification with guest's name and model of vehicle found!
    final updatedInventory = <Map<String, dynamic>>[
      ...initialInventory,
      {
        'vin': '1FMSK8DH0RGA20002',
        'title': '2025 Ford Explorer XLT 4WD',
        'year': 2025,
        'make': 'Ford',
        'model': 'Explorer',
        'trim': 'XLT',
        'condition': 'New',
        'price': 44500.0,
        'location': 'Preston Ford of Hurlock',
        'mileage': 9,
        'drivetrain': '4WD',
        'highlights': ['3rd Row Seating'],
      },
      {
        'vin': '1FA6P8CF9S5300099',
        'title': '2026 Ford Mustang EcoBoost Premium',
        'year': 2026,
        'make': 'Ford',
        'model': 'Mustang',
        'trim': 'EcoBoost Premium',
        'condition': 'New',
        'price': 38995.0,
        'location': 'Boulevard Ford of Millsboro',
        'mileage': 5,
        'drivetrain': 'RWD',
        'highlights': ['Heated Seats'],
      },
    ];

    final secondRun = await LocalScoutEngine.runSearchForSingleGuest(
      created.guest.id,
      slotLabel: '7:30 AM Daily Search',
      mockCandidatesOverride: updatedInventory,
    );
    expect(secondRun.matches.length, 3);
    expect(dispatchedOsNotifications.length, 1);
    expect(
      dispatchedOsNotifications.first['title'],
      'Alex Carter - Match Found - Ford Mustang',
    );
    expect(dispatchedOsNotifications.first['guestName'], 'Alex Carter');
    expect(dispatchedOsNotifications.first['guestPhone'], '302-555-0142');
    expect(dispatchedOsNotifications.first['vehicleModel'], 'Ford Mustang');
    expect(
      dispatchedOsNotifications.first['vehicleTitle'],
      '2026 Ford Mustang EcoBoost Premium',
    );
    expect(dispatchedOsNotifications.first['price'], 38995.0);
    expect(
      dispatchedOsNotifications.first['location'],
      'Boulevard Ford of Millsboro',
    );
    expect(
      dispatchedOsNotifications.first['guestId'],
      created.guest.id,
    );
    expect(MatchNotificationService.instance.unreadCount, 1);

    // 4. Another subsequent search with no new VINs MUST send 0 duplicate notifications!
    await LocalScoutEngine.runSearchForSingleGuest(
      created.guest.id,
      slotLabel: '2:00 PM Daily Search',
      mockCandidatesOverride: updatedInventory,
    );
    expect(dispatchedOsNotifications.length, 1);

    // 5. Post-initial-search Google Drive cloud sync delivering a brand-new Explorer VIN
    // for an existing guest who already completed their initial search MUST ALSO send an Android notification!
    await LocalScoutEngine.mergeCloudSnapshot({
      'guests': [
        {
          'id': created.guest.id,
          'name': created.guest.name,
          'phone': created.guest.phone,
          'createdAt': created.guest.createdAt,
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
          'initialSearchCompleted': true,
          'seenMatchVins': [
            '1FA6P8CF0R5100001',
            '1FMSK8DH0RGA20002',
            '1FA6P8CF9S5300099',
            '1FMSK8FH2SGA99999',
          ],
        },
      ],
      'matches': [
        {
          'id': 'match-cloud-explorer-1',
          'guestId': created.guest.id,
          'vin': '1FMSK8FH2SGA99999',
          'title': '2026 Ford Explorer ST-Line 4WD',
          'year': 2026,
          'make': 'Ford',
          'model': 'Explorer',
          'trim': 'ST-Line',
          'condition': 'New',
          'price': 48250.0,
          'location': 'Preston Ford of Keller',
          'foundAt': DateTime.now().toUtc().toIso8601String(),
          'lastSeenAt': DateTime.now().toUtc().toIso8601String(),
        },
      ],
    });
    expect(dispatchedOsNotifications.length, 2);
    expect(
      dispatchedOsNotifications[1]['title'],
      'Alex Carter - Match Found - Ford Explorer',
    );
    expect(dispatchedOsNotifications[1]['guestName'], 'Alex Carter');
    expect(dispatchedOsNotifications[1]['vehicleModel'], 'Ford Explorer');

    // 6. Verify MatchNotificationsDialog renders guest name + vehicle model, Test Alert button, & navigates on tap
    String? tappedGuestId;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MatchNotificationsDialog(
            onSelectGuest: (gid) => tappedGuestId = gid,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Alex Carter - Match Found - Ford Mustang'),
      findsOneWidget,
    );
    expect(
      find.text('Alex Carter - Match Found - Ford Explorer'),
      findsOneWidget,
    );
    expect(find.text('Android Settings'), findsOneWidget);
    expect(find.text('Test Alert'), findsOneWidget);

    await tester.tap(find.text('Test Alert'));
    await tester.pumpAndSettle();
    expect(dispatchedOsNotifications.length, 3);
    expect(dispatchedOsNotifications[2]['guestName'], 'Sample Guest');
    expect(dispatchedOsNotifications[2]['vehicleModel'], 'Ford Bronco');
    expect(
      dispatchedOsNotifications[2]['title'],
      'Sample Guest - Match Found - Ford Bronco',
    );

    await tester.tap(find.text('Alex Carter - Match Found - Ford Mustang'));
    await tester.pumpAndSettle();
    expect(tappedGuestId, created.guest.id);

    // Drain 700ms GoogleDriveSyncService.scheduleAutoSave timer
    await tester.pump(const Duration(seconds: 1));

    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(notifChannel, null);
    LocalScoutEngine.resetForTest();
  });

  test(
      'CalendarCallEvent.computeSameDaySlot schedules strictly on the same calendar day across morning, afternoon, and late night',
      () {
    // 1. 7:30 AM morning scan -> 10:00 AM - 10:30 AM same day
    final morning =
        CalendarCallEvent.computeSameDaySlot(DateTime(2026, 11, 17, 7, 30));
    expect(morning.eventDate, '2026-11-17');
    expect(morning.startLocal, DateTime(2026, 11, 17, 10, 0));
    expect(morning.endLocal, DateTime(2026, 11, 17, 10, 30));

    // 2. 2:00 PM afternoon scan -> 2:30 PM - 3:00 PM same day
    final afternoon =
        CalendarCallEvent.computeSameDaySlot(DateTime(2026, 11, 17, 14, 0));
    expect(afternoon.eventDate, '2026-11-17');
    expect(afternoon.startLocal, DateTime(2026, 11, 17, 14, 30));
    expect(afternoon.endLocal, DateTime(2026, 11, 17, 15, 0));

    // 3. 11:50 PM late night -> clamped before 23:58 on the exact same calendar day
    final lateNight =
        CalendarCallEvent.computeSameDaySlot(DateTime(2026, 11, 17, 23, 50));
    expect(lateNight.eventDate, '2026-11-17');
    expect(lateNight.startLocal.year, 2026);
    expect(lateNight.startLocal.month, 11);
    expect(lateNight.startLocal.day, 17);
    expect(lateNight.endLocal.day, 17);
    expect(lateNight.endLocal.hour, 23);
    expect(lateNight.endLocal.minute, lessThanOrEqualTo(58));
    expect(lateNight.endLocal.isAfter(lateNight.startLocal), isTrue);

    expect(
      CalendarCallEvent.buildCallTitle(
        clientName: 'Rhonda Vanvorst',
        matchedVehicles: const [
          {'make': 'Lincoln', 'model': 'Nautilus'},
        ],
      ),
      'Call Rhonda Vanvorst — Match Found: Lincoln Nautilus',
    );
    expect(
      CalendarCallEvent.buildCallTitle(
        clientName: 'Rhonda Vanvorst',
        matchedVehicles: const [
          {'make': 'Lincoln', 'model': 'Nautilus'},
          {'make': 'Lincoln', 'model': 'Corsair'},
        ],
      ),
      'Call Rhonda Vanvorst — 2 Vehicle Matches Found (Lincoln Nautilus)',
    );
  });

  testWidgets(
      'App asks for calendar permission and automatically creates a same-day Call Guest calendar event when a match is found',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    const notifChannel = MethodChannel('com.prestonmotor.scout/notifications');
    const calChannel = MethodChannel('com.prestonmotor.scout/calendar');

    String persistedStore =
        '{"guests":[],"matches":[],"notifications":[],"calendarEvents":[]}';
    final dispatchedOsNotifications = <Map<String, dynamic>>[];
    final createdDeviceCalendarEvents = <Map<String, dynamic>>[];
    int permissionRequestsCount = 0;

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      notifChannel,
      (call) async {
        if (call.method == 'requestNotificationPermission' ||
            call.method == 'areNotificationsEnabled') {
          return true;
        }
        if (call.method == 'showMatchNotification') {
          dispatchedOsNotifications
              .add(Map<String, dynamic>.from(call.arguments as Map));
          return true;
        }
        return null;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      calChannel,
      (call) async {
        if (call.method == 'hasCalendarPermission') {
          return permissionRequestsCount > 0;
        }
        if (call.method == 'requestCalendarPermission') {
          permissionRequestsCount++;
          return true;
        }
        if (call.method == 'createSameDayCallEvent') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          createdDeviceCalendarEvents.add(args);
          return <String, dynamic>{
            'created': true,
            'eventId': 'android-cal-${createdDeviceCalendarEvents.length}',
            'provider': 'android_calendar_provider',
            'startEpochMs': args['startEpochMs'],
            'endEpochMs': args['endEpochMs'],
          };
        }
        return null;
      },
    );

    // 1. Startup asks for calendar permission automatically
    await CalendarService.instance.initialize();
    expect(permissionRequestsCount, 1);
    expect(CalendarService.instance.permissionGranted, isTrue);

    // 2. Creating a guest whose search finds a match automatically creates a SAME-DAY call event
    // while keeping initial-search OS notifications at 0!
    final now = DateTime.now();
    final todayStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final created = await LocalScoutEngine.createGuest(
      name: 'Jordan Blake',
      phone: '(302) 555-0199',
      make: 'Ford',
      model: 'Bronco',
      maxPrice: 58000,
      mockCandidatesOverride: [
        {
          'vin': '1FMDE5BH0SLA10001',
          'title': '2025 Ford Bronco Big Bend 4WD',
          'year': 2025,
          'make': 'Ford',
          'model': 'Bronco',
          'trim': 'Big Bend',
          'condition': 'New',
          'price': 45990.0,
          'location': 'Boulevard Ford of Millsboro',
          'mileage': 8,
          'drivetrain': '4WD',
          'highlights': ['4WD', 'Apple CarPlay'],
        },
      ],
    );

    expect(created.matchesFound, 1);
    expect(dispatchedOsNotifications, isEmpty);
    expect(createdDeviceCalendarEvents.length, 1);
    expect(
      createdDeviceCalendarEvents.first['title'],
      'Call Jordan Blake — Match Found: Ford Bronco',
    );
    expect(
      createdDeviceCalendarEvents.first['description'].toString(),
      contains('(302) 555-0199'),
    );
    expect(
      createdDeviceCalendarEvents.first['description'].toString(),
      contains('Boulevard Ford of Millsboro'),
    );

    final startDt = DateTime.fromMillisecondsSinceEpoch(
      createdDeviceCalendarEvents.first['startEpochMs'] as int,
    );
    final endDt = DateTime.fromMillisecondsSinceEpoch(
      createdDeviceCalendarEvents.first['endEpochMs'] as int,
    );
    expect(startDt.year, now.year);
    expect(startDt.month, now.month);
    expect(startDt.day, now.day);
    expect(endDt.day, now.day);

    expect(CalendarService.instance.events.length, 1);
    expect(CalendarService.instance.events.first.eventDate, todayStr);

    // 3. Subsequent search finding a new VIN on the same day updates today's call sheet
    // (without creating a duplicate calendar event) AND fires the OS notification!
    await LocalScoutEngine.runSearchForSingleGuest(
      created.guest.id,
      slotLabel: '2:00 PM Daily Search',
      mockCandidatesOverride: [
        {
          'vin': '1FMDE5BH0SLA10001',
          'title': '2025 Ford Bronco Big Bend 4WD',
          'year': 2025,
          'make': 'Ford',
          'model': 'Bronco',
          'trim': 'Big Bend',
          'condition': 'New',
          'price': 45990.0,
          'location': 'Boulevard Ford of Millsboro',
          'mileage': 8,
          'drivetrain': '4WD',
          'highlights': ['4WD', 'Apple CarPlay'],
        },
        {
          'vin': '1FMDE5BH9SLA20002',
          'title': '2026 Ford Bronco Outer Banks 4WD',
          'year': 2026,
          'make': 'Ford',
          'model': 'Bronco',
          'trim': 'Outer Banks',
          'condition': 'New',
          'price': 51400.0,
          'location': 'Preston Ford of Hurlock',
          'mileage': 4,
          'drivetrain': '4WD',
          'highlights': ['Leather Seats'],
        },
      ],
    );

    expect(CalendarService.instance.events.length, 1);
    expect(createdDeviceCalendarEvents.length, 1);
    expect(
      CalendarService.instance.events.first.title,
      'Call Jordan Blake — 2 Vehicle Matches Found (Ford Bronco)',
    );
    expect(dispatchedOsNotifications.length, 1);
    expect(
      dispatchedOsNotifications.first['title'],
      'Jordan Blake - Match Found - Ford Bronco',
    );

    await tester.pump(const Duration(seconds: 1));

    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(notifChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(calChannel, null);
    LocalScoutEngine.resetForTest();
  });

  testWidgets(
      'CalendarPermissionPromptDialog requests calendar access and CalendarEventsDialog displays scheduled same-day guest calls',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    const calChannel = MethodChannel('com.prestonmotor.scout/calendar');

    int explicitPromptRequests = 0;

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') {
          return '{"guests":[],"matches":[],"notifications":[],"calendarEvents":[]}';
        }
        return true;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      calChannel,
      (call) async {
        if (call.method == 'hasCalendarPermission') return false;
        if (call.method == 'requestCalendarPermission') {
          explicitPromptRequests++;
          return true;
        }
        return null;
      },
    );

    String? selectedGuestId;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton(
                    onPressed: () {
                      showDialog<bool>(
                        context: context,
                        builder: (_) => const CalendarPermissionPromptDialog(),
                      );
                    },
                    child: const Text('Ask Calendar'),
                  ),
                  FilledButton(
                    onPressed: () {
                      showDialog<void>(
                        context: context,
                        builder: (_) => CalendarEventsDialog(
                          onSelectGuest: (gid) => selectedGuestId = gid,
                        ),
                      );
                    },
                    child: const Text('Open Calendar Log'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Ask Calendar'));
    await tester.pumpAndSettle();

    expect(find.text('Allow Calendar Access?'), findsOneWidget);
    expect(find.text('Allow Calendar Access'), findsOneWidget);

    await tester.tap(find.text('Allow Calendar Access'));
    await tester.pumpAndSettle();

    expect(explicitPromptRequests, 1);
    expect(CalendarService.instance.permissionGranted, isTrue);

    // Seed a scheduled same-day call event and verify CalendarEventsDialog displays & navigates
    CalendarService.instance.hydratePersistedState(
      permissionGranted: true,
      promptDismissed: true,
      events: const [
        CalendarCallEvent(
          id: 'cal-test-1',
          guestId: 'guest-jordan',
          guestName: 'Jordan Blake',
          guestPhone: '(302) 555-0199',
          eventDate: '2026-11-17',
          startAt: '2026-11-17T14:30:00',
          endAt: '2026-11-17T15:00:00',
          title: 'Call Jordan Blake — Match Found: Ford Bronco',
          location: 'Boulevard Ford of Millsboro',
          vehicleSummary: 'Ford Bronco',
          provider: 'android_calendar_provider',
          createdAt: '2026-11-17T14:00:00Z',
        ),
      ],
    );

    await tester.tap(find.text('Open Calendar Log'));
    await tester.pumpAndSettle();

    expect(find.text('Same-Day Guest Call Calendar'), findsOneWidget);
    expect(
      find.text('Call Jordan Blake — Match Found: Ford Bronco'),
      findsOneWidget,
    );
    expect(find.textContaining('(302) 555-0199'), findsOneWidget);
    expect(find.textContaining('Boulevard Ford of Millsboro'), findsOneWidget);

    await tester.tap(find.text('Call Jordan Blake — Match Found: Ford Bronco'));
    await tester.pumpAndSettle();
    expect(selectedGuestId, 'guest-jordan');

    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(calChannel, null);
    LocalScoutEngine.resetForTest();
  });

  testWidgets(
      'LocalScoutEngine retains strictly the last 5 backups and supports Overwrite vs Duplicate conflict resolution',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = '{"guests":[],"matches":[],"notifications":[],"backups":[]}';

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    final mockInv = <Map<String, dynamic>>[
      {
        'vin': '1FT8W2BA0TED90001',
        'title': '2026 Ford F-250 XL SuperCab 4WD',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-250',
        'trim': 'XL',
        'condition': 'New',
        'price': 54990.0,
        'location': 'Preston Ford of Hurlock',
        'mileage': 8,
        'drivetrain': '4WD',
        'highlights': ['Tow Hitch'],
      },
    ];

    final createdA = await LocalScoutEngine.createGuest(
      name: 'Taylor Morgan',
      phone: '302-555-0188',
      make: 'Ford',
      model: 'F-250',
      maxPrice: 60000,
      mockCandidatesOverride: mockInv,
    );
    await LocalScoutEngine.addGuestNote(
      guestId: createdA.guest.id,
      text: 'Original note from backup #1',
    );

    final createdB = await LocalScoutEngine.createGuest(
      name: 'Casey Rivera',
      make: 'Ford',
      model: 'F-250',
      maxPrice: 60000,
      mockCandidatesOverride: mockInv,
    );

    // Create 6 manual backups to verify strict cap of 5 newest backups
    for (var i = 1; i <= 6; i++) {
      await LocalScoutEngine.createManualBackup(label: 'Checkpoint #$i');
    }

    final backups = await LocalScoutEngine.getBackups();
    expect(backups.length, 5);
    expect(backups.first.label, 'Checkpoint #6');
    expect(backups.last.label, 'Checkpoint #2');

    final checkpointId = backups.first.id;

    // Modify Taylor Morgan's notes AND delete Casey Rivera
    await LocalScoutEngine.addGuestNote(
      guestId: createdA.guest.id,
      text: 'Edited note after backup',
    );
    await LocalScoutEngine.deleteGuest(createdB.guest.id);

    // Inspect conflicts for Checkpoint #6: Taylor Morgan conflicts (and differs), Casey Rivera is non-conflicting
    final conflictPreview =
        await LocalScoutEngine.inspectBackupConflicts(checkpointId);
    expect(conflictPreview.hasConflicts, isTrue);
    expect(conflictPreview.conflictingGuestNames, contains('Taylor Morgan'));
    expect(conflictPreview.modifiedConflictNames, contains('Taylor Morgan'));
    expect(conflictPreview.nonConflictingGuestNames, contains('Casey Rivera'));

    // 1. Restore with OVERWRITE: Taylor Morgan reverts to 1 note ("Original note from backup #1"), Casey Rivera is restored
    final overwriteRes = await LocalScoutEngine.restoreBackup(
      checkpointId,
      resolution: BackupConflictResolution.overwrite,
    );
    expect(overwriteRes.overwrittenGuests, 1);
    expect(overwriteRes.restoredGuests, 1);
    expect(overwriteRes.duplicatedGuests, 0);

    final afterOverwrite = await LocalScoutEngine.getAllGuests();
    expect(afterOverwrite.length, 2);
    final taylorAfterOverwrite =
        afterOverwrite.firstWhere((g) => g.name == 'Taylor Morgan');
    expect(taylorAfterOverwrite.clientNotes.length, 1);
    expect(
      taylorAfterOverwrite.latestClientNote?.text,
      'Original note from backup #1',
    );

    // 2. Restore Checkpoint #6 again with DUPLICATE: both Taylor Morgan and Casey Rivera now conflict -> creates "(Copy)" entries!
    final duplicateRes = await LocalScoutEngine.restoreBackup(
      checkpointId,
      resolution: BackupConflictResolution.duplicate,
    );
    expect(duplicateRes.duplicatedGuests, 2);
    expect(duplicateRes.overwrittenGuests, 0);

    final afterDuplicate = await LocalScoutEngine.getAllGuests();
    expect(afterDuplicate.length, 4);
    expect(
      afterDuplicate.map((g) => g.name),
      containsAll([
        'Taylor Morgan',
        'Taylor Morgan (Copy)',
        'Casey Rivera',
        'Casey Rivera (Copy)',
      ]),
    );
    final taylorCopy =
        afterDuplicate.firstWhere((g) => g.name == 'Taylor Morgan (Copy)');
    expect(taylorCopy.matchCount, 1);
    expect(taylorCopy.clientNotes.length, 1);

    await tester.pump(const Duration(seconds: 1));
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    LocalScoutEngine.resetForTest();
  });

  testWidgets(
      'SettingsAndChromebookDialog displays last 5 backups, expands backup details, and prompts Overwrite or Duplicate on conflict',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = '{"guests":[],"matches":[],"notifications":[],"backups":[]}';

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    await LocalScoutEngine.createGuest(
      name: 'Morgan Steele',
      make: 'Ford',
      model: 'Bronco',
      maxPrice: 50000,
      mockCandidatesOverride: [
        {
          'vin': '1FMDE5BH0SLA55555',
          'title': '2026 Ford Bronco Big Bend 4WD',
          'year': 2026,
          'make': 'Ford',
          'model': 'Bronco',
          'trim': 'Big Bend',
          'condition': 'New',
          'price': 43990.0,
          'location': 'Boulevard Ford of Millsboro',
          'mileage': 6,
          'drivetrain': '4WD',
          'highlights': ['4WD'],
        },
      ],
    );
    await LocalScoutEngine.createManualBackup(label: 'Morning Backup');

    int onSavedCalls = 0;
    await tester.binding.setSurfaceSize(const Size(1024, 900));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsAndChromebookDialog(
            onSaved: () => onSavedCalls++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Last 5 Backups'), findsOneWidget);
    expect(find.text('Morning Backup'), findsOneWidget);

    // Expand backup details via "View Backup"
    await tester.tap(find.text('View Backup').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Morgan Steele —'), findsOneWidget);

    // Tap "Load Backup" -> conflicts with existing Morgan Steele -> shows Overwrite / Duplicate dialog
    await tester.tap(find.text('Load Backup').first);
    await tester.pumpAndSettle();

    expect(find.text('Conflicting Data Detected'), findsOneWidget);
    expect(find.text('Overwrite Entries'), findsOneWidget);
    expect(find.text('Duplicate Entries'), findsOneWidget);

    // Choose "Duplicate Entries"
    await tester.tap(find.text('Duplicate Entries'));
    await tester.pumpAndSettle();

    expect(onSavedCalls, 1);
    final guests = await LocalScoutEngine.getAllGuests();
    expect(guests.length, 2);
    expect(
      guests.map((g) => g.name),
      containsAll(['Morgan Steele', 'Morgan Steele (Copy)']),
    );

    await tester.pump(const Duration(seconds: 1));
    await tester.binding.setSurfaceSize(null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    LocalScoutEngine.resetForTest();
  });

  test(
      'Natural-language query "Ford F150. 6.5ft bed. XLT." parses Ford F-150 XLT 6.5ft bed and returns ONLY matching vehicles',
      () {
    final normalized = LocalScoutEngine.normalizeSpecsForTest({
      'id': 'guest-nl-f150',
      'name': 'Chris Miller',
      'notes': 'Ford F150. 6.5ft bed. XLT.',
      'createdAt': '2026-11-19T12:00:00Z',
    });

    expect(normalized['make'], 'Ford');
    expect(normalized['model'], 'F-150');
    expect(normalized['trim'], 'XLT');
    expect(normalized['bedLength'], "6.5'");

    final guest = GuestProfile.fromJson(normalized);
    expect(guest.make, 'Ford');
    expect(guest.model, 'F-150');
    expect(guest.trim, 'XLT');
    expect(guest.bedLength, "6.5'");
    expect(guest.targetVehicleLabel, 'Ford F-150 XLT • 6.5 ft Bed');

    final mixedInventory = <Map<String, dynamic>>[
      // 1. SHOULD MATCH: New 2026 Ford F-150 XLT with DMS-verified 6.5' bed
      {
        'vin': '1FTFW3L81TKE78366',
        'title': '2026 Ford F-150 XLT',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'bedLength': "6.5'",
        'bodyStyle': 'SuperCrew Cab',
        'condition': 'New',
        'price': 50509.0,
        'location': 'Preston Ford Aberdeen, MD',
        'drivetrain': '4WD',
        'highlights': ['6.5 ft Bed', '4WD/AWD', 'Blind Spot Monitor'],
        'commentsSummary': 'New 2026 Ford F-150 XLT in Oxford White.',
      },
      // 2. SHOULD MATCH: Pre-Owned 2024 Ford F-150 XLT whose build comments specify 6.5' bed
      {
        'vin': '1FTFW3L87RKF38272',
        'title': '2024 Ford F-150 XLT',
        'year': 2024,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'bedLength': '',
        'bodyStyle': 'SuperCrew Cab',
        'condition': 'Pre-Owned',
        'price': 39700.0,
        'location': 'Preston Ford Hurlock, MD',
        'drivetrain': '4WD',
        'highlights': ['Remote Start', 'Tow Hitch'],
        'commentsSummary':
            "2024 Ford F-150 XLT SuperCrew 4x4 3.5L EcoBoost FX4 6.5' Bed 36-Gallon Tank.",
      },
      // 3. MUST REJECT: Ford F-150 XLT with 5.5-ft bed
      {
        'vin': '1FTFW1E51PKF81199',
        'title': '2023 Ford F-150 XLT',
        'year': 2023,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'bedLength': "5.5'",
        'bodyStyle': 'SuperCrew Cab',
        'condition': 'Pre-Owned',
        'price': 36900.0,
        'location': 'Preston Ford Hurlock, MD',
        'drivetrain': '4WD',
        'highlights': ['4WD'],
        'commentsSummary': '145-inch wheelbase SuperCrew with 5.5-foot bed.',
      },
      // 4. MUST REJECT: Ford F-150 XLT with unverified/unknown bed
      {
        'vin': '1FTFW3L80TKD99999',
        'title': '2026 Ford F-150 XLT',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'bedLength': '',
        'bodyStyle': 'SuperCrew Cab',
        'condition': 'New',
        'price': 49200.0,
        'location': 'Preston Ford Denton, MD',
        'drivetrain': '4WD',
        'highlights': ['4WD'],
        'commentsSummary': 'New 2026 Ford F-150 XLT SuperCrew.',
      },
      // 5. MUST REJECT: Ford F-150 XL (wrong trim!) even though it has 6.5' bed
      {
        'vin': '1FTEX1KP0TKE11111',
        'title': '2026 Ford F-150 XL',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XL',
        'bedLength': "6.5'",
        'bodyStyle': 'SuperCab',
        'condition': 'New',
        'price': 42500.0,
        'location': 'Preston Ford Hurlock, MD',
        'drivetrain': '4WD',
        'highlights': ['6.5 ft Bed'],
        'commentsSummary': 'SuperCab 6.5ft bed XL work truck.',
      },
      // 6. MUST REJECT: Ford F-150 Lariat (wrong trim!) even though it has 6.5' bed
      {
        'vin': '1FTFW5L80TKE22222',
        'title': '2026 Ford F-150 LARIAT',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'LARIAT',
        'bedLength': "6.5'",
        'bodyStyle': 'SuperCrew Cab',
        'condition': 'New',
        'price': 64900.0,
        'location': 'Boulevard Ford of Millsboro',
        'drivetrain': '4WD',
        'highlights': ['6.5 ft Bed'],
        'commentsSummary': 'Lariat 6.5ft box.',
      },
      // 7. MUST REJECT: Ford F-250 XLT (wrong model!)
      {
        'vin': '1FT7X2BT0TEC33333',
        'title': '2026 Ford Super Duty F-250 SRW XLT',
        'year': 2026,
        'make': 'Ford',
        'model': 'Super Duty F-250 SRW',
        'trim': 'XLT',
        'bedLength': "6.5'",
        'bodyStyle': 'SuperCab',
        'condition': 'New',
        'price': 55900.0,
        'location': 'Preston Ford Hurlock, MD',
        'drivetrain': '4WD',
        'highlights': ['4WD'],
        'commentsSummary': 'Super Duty XLT.',
      },
    ];

    final matches = LocalScoutEngine.evaluateAllForTest(guest, mixedInventory);
    expect(matches.length, 2);
    final matchedVins =
        matches.map((m) => (m['vehicle'] as Map)['vin'].toString()).toSet();
    expect(matchedVins, {'1FTFW3L81TKE78366', '1FTFW3L87RKF38272'});

    for (final m in matches) {
      final feats = (m['matchedFeatures'] as List).cast<String>();
      expect(feats, contains('6.5 ft Bed (Verified)'));
      expect(feats, contains('XLT Trim Package'));
    }

    // Word-boundary trim check: searching "Ford F150. XL." must NOT match XLT!
    final xlGuest = GuestProfile.fromJson(
      LocalScoutEngine.normalizeSpecsForTest({
        'id': 'guest-xl-only',
        'name': 'XL Buyer',
        'notes': 'Ford F150. XL.',
        'createdAt': '2026-11-19T12:00:00Z',
      }),
    );
    final xlMatches =
        LocalScoutEngine.evaluateAllForTest(xlGuest, mixedInventory);
    expect(xlMatches.length, 1);
    expect((xlMatches.first['vehicle'] as Map)['vin'], '1FTEX1KP0TKE11111');

    // Model disambiguation check: searching "Ford Bronco" must NOT match "Bronco Sport"!
    expect(
      NaturalLanguageVehicleParser.doesVehicleMatchModel(
        'Bronco',
        {'model': 'Bronco Sport', 'title': '2026 Ford Bronco Sport Big Bend'},
      ),
      isFalse,
    );
    expect(
      NaturalLanguageVehicleParser.doesVehicleMatchModel(
        'Bronco',
        {'model': 'Bronco', 'title': '2026 Ford Bronco Badlands'},
      ),
      isTrue,
    );
  });

  testWidgets(
      'HomeIntakeScreen displays live Understood Search Criteria chips when entering "Ford F150. 6.5ft bed. XLT." in natural-language field',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 1100));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeIntakeScreen(
            status: const SystemStatus(
              totalGuests: 3,
              totalMatches: 42,
              nextScheduledRunLabel: 'Today at 2:00 PM',
              timeZone: 'America/New_York',
              isRunning: false,
              geminiConfigured: true,
              geminiModel: 'gemini-2.5-flash',
            ),
            onGuestCreated: () {},
            onOpenGuestMatches: (_) {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('parsed_natural_language_summary')),
      findsNothing,
    );

    await tester.enterText(
      find.byKey(const ValueKey('natural_language_search_input')),
      'Ford F150. 6.5ft bed. XLT.',
    );
    await tester.pumpAndSettle();

    final summaryBox =
        find.byKey(const ValueKey('parsed_natural_language_summary'));
    expect(summaryBox, findsOneWidget);
    expect(
      find.descendant(of: summaryBox, matching: find.text('Make: Ford')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summaryBox, matching: find.text('Model: F-150')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summaryBox, matching: find.text('Trim: XLT')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summaryBox, matching: find.text('Bed: 6.5 ft Bed')),
      findsOneWidget,
    );

    await tester.binding.setSurfaceSize(null);
  });

  test(
      'NhtsaRecallService validates 17-character VINs, parses DD/MM/YYYY NHTSA dates, and disambiguates NHTSA recall model taxonomy',
      () {
    final ok = NhtsaRecallService.validateAndNormalizeVin('1ftfw3l87rkf38272');
    expect(ok.valid, isTrue);
    expect(ok.vin, '1FTFW3L87RKF38272');

    final shortVin = NhtsaRecallService.validateAndNormalizeVin('1FTFW3L87');
    expect(shortVin.valid, isFalse);
    expect(shortVin.error, contains('17 characters'));

    final badLetter =
        NhtsaRecallService.validateAndNormalizeVin('1FTFW3L87RKFO8272');
    expect(badLetter.valid, isFalse);
    expect(badLetter.error, contains('I, O, or Q'));

    final parsedDate = NhtsaRecallService.parseNhtsaReportDate('10/05/2024');
    expect(parsedDate.isoDate, '2024-05-10');
    expect(parsedDate.displayDate, 'May 10, 2024');

    const decodedBronco4Dr = DecodedVinVehicle(
      vin: '1FMDE5BH0SLA10001',
      year: 2025,
      make: 'Ford',
      model: 'Bronco',
      doors: '4',
      fuelType: 'Gasoline',
    );
    final broncoModels = NhtsaRecallService.selectMatchingNhtsaRecallModels(
      decodedBronco4Dr,
      const ['BRONCO 2DR', 'BRONCO 4DR', 'BRONCO SPORT'],
    );
    expect(broncoModels, contains('BRONCO 4DR'));
    expect(broncoModels, isNot(contains('BRONCO 2DR')));
    expect(broncoModels, isNot(contains('BRONCO SPORT')));
  });

  testWidgets(
      'MainShellScreen exposes Page 3 (VIN Recall Check) and VinRecallScreen checks www.nhtsa.gov/recalls via Gemini',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'recallChecks': [],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    NhtsaRecallService.mockCheckHandler = (vin) async {
      if (vin == '1FTFW3L87RKF38272') {
        return VinRecallCheckResult(
          id: 'test-recall-1',
          vin: vin,
          nhtsaUrl: 'https://www.nhtsa.gov/recalls?vin=$vin',
          nhtsaSiteReachable: true,
          checkedAt: '2026-11-20T15:00:00Z',
          agentMode: 'gemini (gemini-2.5-flash)',
          vehicleTitle: '2024 Ford F-150 XLT',
          vehicle: DecodedVinVehicle(
            vin: vin,
            year: 2024,
            make: 'Ford',
            model: 'F-150',
            trim: 'XLT',
            bodyClass: 'Pickup • Crew Cab',
            driveType: '4WD',
            engine: '5.0L 8-Cyl Gasoline',
            fuelType: 'Gasoline',
            plant: 'Dearborn, Michigan, United States',
          ),
          queriedModels: const ['F-150'],
          hasRecalls: true,
          recallCount: 1,
          totalModelRecalls: 1,
          verdictHeadline: '1 NHTSA Recall Campaign Found for 2024 Ford F-150 XLT',
          geminiSummary:
              'Gemini checked www.nhtsa.gov/recalls for VIN 1FTFW3L87RKF38272 and identified 1 applicable NHTSA safety recall campaign.',
          recommendedAction:
              'Verify VIN repair completion on www.nhtsa.gov/recalls or with Ford service.',
          recalls: const [
            NhtsaRecallCampaign(
              campaignNumber: '25V011000',
              manufacturer: 'Ford Motor Company',
              component: 'ELECTRICAL SYSTEM: INSTRUMENT CLUSTER',
              reportDate: 'Jan 15, 2025',
              reportIsoDate: '2025-01-15',
              summary: 'Instrument panel cluster software may blank out while driving.',
              consequence: 'Loss of speedometer display increases risk of a crash.',
              remedy: 'Dealers will update the IPC software free of charge.',
              overTheAirUpdate: true,
              applicability: 'Matches Decoded Vehicle',
              geminiNote: 'Applies to 2024 Ford F-150 XLT builds.',
            ),
          ],
        );
      }
      return VinRecallCheckResult(
        id: 'test-recall-clean',
        vin: vin,
        nhtsaUrl: 'https://www.nhtsa.gov/recalls?vin=$vin',
        nhtsaSiteReachable: true,
        checkedAt: '2026-11-20T15:05:00Z',
        agentMode: 'gemini (gemini-2.5-flash)',
        vehicleTitle: '2026 Ford F-250 XL',
        vehicle: DecodedVinVehicle(
          vin: vin,
          year: 2026,
          make: 'Ford',
          model: 'F-250',
          trim: 'XL',
        ),
        queriedModels: const ['F-250 SD'],
        hasRecalls: false,
        recallCount: 0,
        totalModelRecalls: 0,
        verdictHeadline: 'No Matching NHTSA Recalls Found for 2026 Ford F-250 XL',
        geminiSummary:
            'Checked www.nhtsa.gov/recalls for VIN $vin: 0 safety recall campaigns are on file.',
        recommendedAction: 'No open NHTSA recalls found.',
        recalls: const [],
      );
    };

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1100);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: MainShellScreen(
          themeMode: ThemeMode.light,
          onToggleTheme: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify Page 3 navigation tab exists and switches to VinRecallScreen
    expect(find.text('VIN Recall Check'), findsOneWidget);
    await tester.tap(find.text('VIN Recall Check'));
    await tester.pumpAndSettle();

    expect(find.byType(VinRecallScreen), findsOneWidget);
    expect(find.text('Gemini NHTSA VIN Recall Checker'), findsOneWidget);
    expect(find.byKey(const ValueKey('vin_recall_input')), findsOneWidget);

    // 1. Check a VIN that has an active NHTSA recall campaign
    await tester.enterText(
      find.byKey(const ValueKey('vin_recall_input')),
      '1ftfw3l87rkf38272',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('check_vin_recalls_button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('vin_recall_verdict_card')), findsOneWidget);
    expect(find.text('1 INCOMPLETE RECALL FOUND'), findsOneWidget);
    expect(
      find.text('1 NHTSA Recall Campaign Found for 2024 Ford F-150 XLT'),
      findsOneWidget,
    );
    expect(find.text('NHTSA #25V011000'), findsOneWidget);
    expect(
      find.text('ELECTRICAL SYSTEM: INSTRUMENT CLUSTER'),
      findsOneWidget,
    );

    // 2. Check a VIN with 0 recalls
    await tester.enterText(
      find.byKey(const ValueKey('vin_recall_input')),
      '1FT7X2BA0TED12345',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('check_vin_recalls_button')));
    await tester.pumpAndSettle();

    expect(find.text('0 MATCHING NHTSA RECALLS'), findsOneWidget);
    expect(
      find.text('No Matching NHTSA Recalls Found for 2026 Ford F-250 XL'),
      findsOneWidget,
    );

    NhtsaRecallService.mockCheckHandler = null;
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'Clicking a VIN number or Stock number immediately copies the clean value to clipboard with one click',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String clipboardText = '';

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map?;
          clipboardText = args?['text']?.toString() ?? '';
          return null;
        }
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': clipboardText};
        }
        return null;
      },
    );

    final persistedStore = jsonEncode({
      'guests': [
        {
          'id': 'guest-copy-1',
          'name': 'Taylor Reed',
          'make': 'Ford',
          'model': 'F-150',
          'createdAt': '2026-11-20T12:00:00Z',
          'initialSearchCompleted': true,
        }
      ],
      'matches': [
        {
          'id': 'match-copy-1',
          'guestId': 'guest-copy-1',
          'vin': '1FTFW3L87RKF38272',
          'stockNumber': 'K60421',
          'title': '2024 Ford F-150 XLT',
          'price': 48990.0,
          'location': 'Preston Ford of Hurlock',
          'mileage': 15,
          'condition': 'New',
          'foundAt': '2026-11-20T12:05:00Z',
          'lastSeenAt': '2026-11-20T12:05:00Z',
        }
      ],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        return true;
      },
    );

    int cardOpenCount = 0;
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1100, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // 1. Test 1-click copy on GuestMatchesScreen match card without triggering card open
    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: 'guest-copy-1',
          onDataChanged: () {},
          onSelectMatch: (_, _) => cardOpenCount++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('VIN: 1FTFW3L87RKF38272'), findsOneWidget);
    expect(find.text('Stock #K60421'), findsOneWidget);

    await tester.tap(find.text('VIN: 1FTFW3L87RKF38272'));
    await tester.pump();
    expect(clipboardText, '1FTFW3L87RKF38272');
    expect(cardOpenCount, 0);
    expect(
      find.text('Copied VIN to clipboard: 1FTFW3L87RKF38272'),
      findsOneWidget,
    );

    await tester.tap(find.text('Stock #K60421'));
    await tester.pump();
    expect(clipboardText, 'K60421');
    expect(cardOpenCount, 0);
    expect(
      find.text('Copied Stock # to clipboard: K60421'),
      findsOneWidget,
    );

    // Drain badge reset timer
    await tester.pump(const Duration(seconds: 3));

    // 2. Test 1-click copy on MatchDetailScreen
    const guest = GuestProfile(
      id: 'guest-copy-1',
      name: 'Taylor Reed',
      createdAt: '2026-11-20T12:00:00Z',
    );
    const detailMatch = VehicleMatch(
      id: 'match-copy-2',
      guestId: 'guest-copy-1',
      vin: '2LMPJ8KP3LBL00851',
      stockNumber: 'GLM26149A',
      title: '2020 Lincoln Nautilus Reserve',
      price: 19500,
      location: 'Boulevard Ford of Millsboro',
      foundAt: '2026-11-20T12:05:00Z',
      lastSeenAt: '2026-11-20T12:05:00Z',
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: MatchDetailScreen(match: detailMatch, guest: guest),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('VIN: 2LMPJ8KP3LBL00851'));
    await tester.pump();
    expect(clipboardText, '2LMPJ8KP3LBL00851');

    await tester.tap(find.text('Stock #GLM26149A'));
    await tester.pump();
    expect(clipboardText, 'GLM26149A');

    await tester.pump(const Duration(seconds: 3));

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets(
      'HomeIntakeScreen allows choosing multiple colors on initial search and matches vehicles in any selected color',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1100, 1200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeIntakeScreen(
            status: const SystemStatus(geminiConfigured: true),
            onGuestCreated: () {},
            onOpenGuestMatches: (_) {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Exterior Colors section is tucked under a collapsed dropdown by default
    expect(
      find.byKey(const ValueKey('dropdown_exterior_colors')),
      findsOneWidget,
    );
    expect(find.text('Any Color'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('multi_exterior_color_selector')),
      findsNothing,
    );

    // Expand the Exterior Colors dropdown
    await tester.tap(find.byKey(const ValueKey('dropdown_exterior_colors')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('multi_exterior_color_selector')),
      findsOneWidget,
    );

    // Select 3 colors: White, Blue, and Gray
    await tester.ensureVisible(find.byKey(const ValueKey('color_chip_white')));
    await tester.tap(find.byKey(const ValueKey('color_chip_white')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('color_chip_blue')));
    await tester.tap(find.byKey(const ValueKey('color_chip_blue')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('color_chip_gray')));
    await tester.tap(find.byKey(const ValueKey('color_chip_gray')));
    await tester.pumpAndSettle();

    expect(find.text('3 selected (matches any)'), findsOneWidget);
    expect(find.text('3 selected: White, Blue +1'), findsOneWidget);
    expect(find.text('Colors: White, Blue, Gray'), findsOneWidget);

    // Also add a custom OEM paint color ("Rapid Red")
    final customColorInput =
        find.byKey(const ValueKey('custom_exterior_color_input'));
    await tester.ensureVisible(customColorInput);
    await tester.enterText(customColorInput, 'Rapid Red');
    final addCustomColorBtn =
        find.byKey(const ValueKey('add_custom_color_button'));
    await tester.ensureVisible(addCustomColorBtn);
    await tester.tap(addCustomColorBtn);
    await tester.pumpAndSettle();

    expect(find.text('4 selected (matches any)'), findsOneWidget);
    expect(find.text('Colors: White, Blue, Gray, Rapid Red'), findsOneWidget);

    // Verify engine evaluation matches ANY of the chosen colors (including OEM paint names
    // like Oxford White, Velocity Blue, Carbonized Gray Metallic, Rapid Red) and excludes Black/Green
    final multiColorGuest = GuestProfile.fromJson(
      LocalScoutEngine.normalizeSpecsForTest({
        'id': 'guest-multicolor',
        'name': 'Casey Morgan',
        'make': 'Ford',
        'model': 'F-150',
        'exteriorColor': 'White, Blue, Gray, Rapid Red',
        'createdAt': '2026-11-20T16:00:00Z',
      }),
    );

    final sampleInventory = <Map<String, dynamic>>[
      {
        'vin': '1FTFW1E50TFA10001',
        'title': '2026 Ford F-150 XLT',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 51000.0,
        'location': 'Preston Ford of Hurlock',
        'exteriorColor': 'Oxford White',
      },
      {
        'vin': '1FTFW1E50TFA10002',
        'title': '2026 Ford F-150 XLT',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 52000.0,
        'location': 'Boulevard Ford of Millsboro',
        'exteriorColor': 'Antimatter Blue Metallic',
      },
      {
        'vin': '1FTFW1E50TFA10003',
        'title': '2026 Ford F-150 Lariat',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'Lariat',
        'condition': 'New',
        'price': 56000.0,
        'location': 'Preston Ford of Denton',
        'exteriorColor': 'Carbonized Gray Metallic',
      },
      {
        'vin': '1FTFW1E50TFA10004',
        'title': '2026 Ford F-150 Lariat',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'Lariat',
        'condition': 'New',
        'price': 56500.0,
        'location': 'Preston Ford of Keller',
        'exteriorColor': 'Rapid Red Metallic Tinted Clearcoat',
      },
      {
        'vin': '1FTFW1E50TFA10005',
        'title': '2026 Ford F-150 XLT',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 50500.0,
        'location': 'Preston Ford of Hurlock',
        'exteriorColor': 'Agate Black Metallic',
      },
      {
        'vin': '1FTFW1E50TFA10006',
        'title': '2026 Ford F-150 XLT',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 50900.0,
        'location': 'Preston Ford of Hurlock',
        'exteriorColor': 'Eruption Green Metallic',
      },
    ];

    final matches =
        LocalScoutEngine.evaluateAllForTest(multiColorGuest, sampleInventory);
    final matchedVins =
        matches.map((m) => (m['vehicle'] as Map)['vin'].toString()).toSet();

    expect(matches.length, 4);
    expect(matchedVins, containsAll([
      '1FTFW1E50TFA10001',
      '1FTFW1E50TFA10002',
      '1FTFW1E50TFA10003',
      '1FTFW1E50TFA10004',
    ]));
    expect(matchedVins, isNot(contains('1FTFW1E50TFA10005')));
    expect(matchedVins, isNot(contains('1FTFW1E50TFA10006')));

    LocalScoutEngine.resetForTest();
  });

  testWidgets(
      'Search criteria can be edited inside the Vehicle Matches page after initial search, clearing stale matches and re-evaluating',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    final mockInventory = <Map<String, dynamic>>[
      {
        'vin': '1FTFW3L87RKF10001',
        'stockNumber': 'K1001',
        'title': '2025 Ford F-150 XLT',
        'year': 2025,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'bedLength': '5.5',
        'condition': 'New',
        'price': 49900.0,
        'location': 'Preston Ford of Hurlock',
        'drivetrain': '4WD',
        'exteriorColor': 'Oxford White',
      },
      {
        'vin': '1FTFW5L89RKF20002',
        'stockNumber': 'K2002',
        'title': '2025 Ford F-150 Lariat',
        'year': 2025,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'Lariat',
        'bedLength': '6.5',
        'condition': 'New',
        'price': 59500.0,
        'location': 'Boulevard Ford of Millsboro',
        'drivetrain': '4WD',
        'exteriorColor': 'Antimatter Blue Metallic',
      },
    ];

    // 1. Run initial search for Ford F-150 XLT under $55,000 -> matches ONLY K1001 (XLT)
    final initial = await LocalScoutEngine.createGuest(
      name: 'Morgan Hayes',
      make: 'Ford',
      model: 'F-150',
      trim: 'XLT',
      maxPrice: 55000,
      exteriorColor: 'White',
      mockCandidatesOverride: mockInventory,
    );
    expect(initial.matchesFound, 1);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // 2. Open GuestMatchesScreen after initial search and verify Edit Search buttons & pre-populated dialog
    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: initial.guest.id,
          onDataChanged: () {},
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('appbar_edit_search_button')), findsOneWidget);
    final targetId = initial.guest.effectiveTargets.first.id;
    final cardEditBtn = find.byKey(ValueKey('edit_vehicle_target_$targetId'));
    expect(cardEditBtn, findsOneWidget);
    expect(find.text('2025 Ford F-150 XLT'), findsOneWidget);

    // Tap Edit Search inside the Vehicle Matches page
    await tester.tap(cardEditBtn);
    await tester.pumpAndSettle();

    expect(
      find.text('Edit Search Criteria for Morgan Hayes'),
      findsOneWidget,
    );
    expect(find.text('Save Changes & Re-Search'), findsOneWidget);

    // Verify existing criteria are pre-populated in the Edit Search dialog
    final trimField = tester.widget<TextField>(
      find.byKey(const ValueKey('dialog_trim_input')),
    );
    expect(trimField.controller?.text, 'XLT');
    expect(find.text('1 selected (matches any)'), findsOneWidget);

    // Close dialog cleanly, then verify engine updateVehicleTargetOnGuest replaces XLT with Lariat 6.5ft Blue
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    final updated = await LocalScoutEngine.updateVehicleTargetOnGuest(
      guestId: initial.guest.id,
      targetId: targetId,
      condition: 'New',
      make: 'Ford',
      model: 'F-150',
      trim: 'Lariat',
      bedLength: '6.5',
      maxPrice: 62000,
      drivetrain: '4WD',
      exteriorColor: 'Blue, Gray',
      mockCandidatesOverride: mockInventory,
    );

    // Stale XLT match (1FTFW3L87RKF10001) is removed; only Lariat 6.5ft Blue (1FTFW5L89RKF20002) remains!
    expect(updated.guest.trim, 'Lariat');
    expect(updated.guest.bedLength, '6.5');
    expect(updated.guest.exteriorColor, 'Blue, Gray');
    expect(updated.matches.length, 1);
    expect(updated.matches.first.vin, '1FTFW5L89RKF20002');
    expect(updated.matches.first.title, '2025 Ford F-150 Lariat');

    // Drain 700ms GoogleDriveSyncService.scheduleAutoSave debounce timer
    await tester.pump(const Duration(seconds: 1));

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'NhtsaRecallService differentiates Complete vs. Incomplete recalls per VIN (UTF-16LE Base64, OEM recall extraction, HTML parsing, and reconciliation)',
      () {
    // 1. UTF-16LE Base64 VIN encoding matches Node Buffer.from(vin, 'utf16le').toString('base64')
    expect(
      NhtsaRecallService.encodeVinUtf16LeBase64('1FM5K8B80HGA84949'),
      'MQBGAE0ANQBLADgAQgA4ADAAaABnAGEAOAA0ADkANAA5AA=='
          .replaceAll('aABnAGEA', 'SABHAEEA'),
    );
    expect(
      NhtsaRecallService.extractOemRecallNumber([
        "Dealers will inspect and replace the molding. Ford's number for this recall is 25S53.",
      ]),
      '25S53',
    );
    expect(NhtsaRecallService.normalizeNhtsaPrefix('25V347000'), '25V347');

    // 2. Parse 0-open-recall HTML vs 1-open-recall HTML
    final cleanParsed = NhtsaRecallService.parseVinOpenRecallHtml('''
      <!-- Open Recall Check-->
      <div class="card"><p class="large-title">Open Recall Check</p>
      <div class="card-footer"><span>No Open Recalls</span></div></div>
    ''');
    expect(cleanParsed.verified, isTrue);
    expect(cleanParsed.openRecallCount, 0);
    expect(cleanParsed.openRecalls, isEmpty);

    final openParsed = NhtsaRecallService.parseVinOpenRecallHtml('''
      <p class="large-title">Open Recall Check</p>
      <span>1 Open Recall</span>
      <div id="recallSection">
        <div class="rTableBody">
          <div class="rTableRow">
            <div class="rTableCell"><span>05/27/2025</span></div>
            <div class="rTableCell"><span>Safety</span></div>
            <div class="rTableCell"><span>25V347 / 25S53</span></div>
            <div class="rTableCell w-40">
              <span>Safety Recall: EXTERIOR B-PILLAR APPLIQUE MOLDING INSPECTION</span><br/><span>Status: Remedy Not Available</span>
            </div>
          </div>
        </div>
        <!-- Mobile -->
        <div class="rTableRow"><div class="rTableCell">Duplicate mobile row ignored</div></div>
      </div>
    ''');
    expect(openParsed.verified, isTrue);
    expect(openParsed.openRecallCount, 1);
    expect(openParsed.openRecalls.length, 1);
    expect(openParsed.openRecalls.first.nhtsaPrefix, '25V347');
    expect(openParsed.openRecalls.first.oemRecallNumber, '25S53');
    expect(openParsed.openRecalls.first.statusText, 'Remedy Not Available');

    // 3. Reconcile 3 model-level NHTSA recalls against the 1 open VIN recall -> 1 Incomplete + 2 Complete
    const decoded = DecodedVinVehicle(
      vin: '1FM5K8B80HGA84949',
      year: 2017,
      make: 'Ford',
      model: 'Explorer',
    );
    final reconciled = NhtsaRecallService.reconcileVinRecallCompletion(
      decoded: decoded,
      vinOpenCheck: openParsed,
      recalls: const [
        NhtsaRecallCampaign(
          campaignNumber: '24V100000',
          component: 'REAR SUSPENSION TOE LINK',
          reportDate: 'Feb 12, 2024',
          reportIsoDate: '2024-02-12',
          remedy: "Dealers will replace toe links. Ford's number for this recall is 24S11.",
        ),
        NhtsaRecallCampaign(
          campaignNumber: '25V347000',
          component: 'EXTERIOR B-PILLAR APPLIQUE MOLDING',
          reportDate: 'May 27, 2025',
          reportIsoDate: '2025-05-27',
          remedy: "Remedy is currently under development. Ford's number for this recall is 25S53.",
        ),
        NhtsaRecallCampaign(
          campaignNumber: '23V200000',
          component: 'REAR VIEW CAMERA',
          reportDate: 'Mar 10, 2023',
          reportIsoDate: '2023-03-10',
          remedy: "Dealers will update software. Ford's number for this recall is 23S22.",
        ),
      ],
    );

    expect(reconciled.vinCompletionVerified, isTrue);
    expect(reconciled.incompleteCount, 1);
    expect(reconciled.completeCount, 2);
    // Incomplete recall is sorted first
    expect(reconciled.recalls.first.campaignNumber, '25V347000');
    expect(reconciled.recalls.first.oemRecallNumber, '25S53');
    expect(reconciled.recalls.first.completionStatus, 'incomplete_no_remedy');
    expect(reconciled.recalls.first.isIncomplete, isTrue);
    expect(reconciled.recalls[1].isComplete, isTrue);
    expect(reconciled.recalls[2].isComplete, isTrue);
  });

  testWidgets(
      'VinRecallScreen differentiates Incomplete vs. Complete recalls, filters by status, and toggles Mark Complete / Mark Incomplete',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'recallChecks': [],
      'recallStatusOverrides': {},
      'recallResultsByVin': {},
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    NhtsaRecallService.mockCheckHandler = (vin) async {
      return VinRecallCheckResult(
        id: 'recall-explorer-mix',
        vin: vin,
        nhtsaUrl: 'https://www.nhtsa.gov/recalls?vin=$vin',
        nhtsaSiteReachable: true,
        vinCompletionVerified: true,
        checkedAt: '2026-11-20T16:30:00Z',
        agentMode: 'gemini (gemini-2.5-flash)',
        vehicleTitle: '2017 Ford Explorer Base',
        vehicle: DecodedVinVehicle(
          vin: vin,
          year: 2017,
          make: 'Ford',
          model: 'Explorer',
          trim: 'Base',
        ),
        queriedModels: const ['EXPLORER'],
        hasRecalls: true,
        recallCount: 1,
        incompleteCount: 1,
        completeCount: 2,
        totalModelRecalls: 3,
        verdictHeadline:
            '1 Incomplete Recall • 2 Complete Recalls for 2017 Ford Explorer Base',
        geminiSummary:
            'VIN $vin has 1 INCOMPLETE (open) recall and 2 COMPLETE (closed) recalls.',
        recommendedAction:
            'Schedule Ford Service repair for open campaign 25V347000.',
        recalls: const [
          NhtsaRecallCampaign(
            campaignNumber: '25V347000',
            oemRecallNumber: '25S53',
            manufacturer: 'Ford Motor Company',
            component: 'STRUCTURE: BODY: EXTERIOR MOLDING',
            reportDate: 'May 27, 2025',
            reportIsoDate: '2025-05-27',
            summary: 'B-pillar exterior applique trim may detach.',
            remedy: 'Dealers will inspect and replace B-pillar molding.',
            completionStatus: 'incomplete_no_remedy',
            completionSource: 'vin_live_lookup',
            remedyAvailable: false,
            vinStatusNote:
                'Confirmed INCOMPLETE on this VIN (Remedy Not Available).',
          ),
          NhtsaRecallCampaign(
            campaignNumber: '24V100000',
            oemRecallNumber: '24S11',
            manufacturer: 'Ford Motor Company',
            component: 'SUSPENSION: REAR TOE LINK',
            reportDate: 'Feb 12, 2024',
            reportIsoDate: '2024-02-12',
            summary: 'Rear toe link fracture inspection.',
            remedy: 'Dealers replaced rear suspension toe links.',
            completionStatus: 'complete',
            completionSource: 'vin_live_lookup',
            remedyAvailable: true,
            vinStatusNote: 'Confirmed COMPLETE / CLOSED on this VIN.',
          ),
          NhtsaRecallCampaign(
            campaignNumber: '23V200000',
            oemRecallNumber: '23S22',
            manufacturer: 'Ford Motor Company',
            component: 'BACK OVER PREVENTION: CAMERA',
            reportDate: 'Mar 10, 2023',
            reportIsoDate: '2023-03-10',
            summary: 'Rear view camera image blue screen.',
            remedy: 'Software update completed.',
            completionStatus: 'complete',
            completionSource: 'vin_live_lookup',
            remedyAvailable: true,
            vinStatusNote: 'Confirmed COMPLETE / CLOSED on this VIN.',
          ),
        ],
      );
    };

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: VinRecallScreen(
            initialVin: '1FM5K8B80HGA84949',
            autoCheckOnInit: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify Complete vs. Incomplete KPI cards & badges
    expect(find.text('1 INCOMPLETE RECALL FOUND'), findsOneWidget);
    expect(find.text('1 Incomplete (Open)'), findsOneWidget);
    expect(find.text('2 Complete (Closed)'), findsOneWidget);
    expect(find.text('INCOMPLETE • REMEDY NOT AVAILABLE'), findsOneWidget);
    expect(find.text('OEM #25S53'), findsOneWidget);
    expect(find.text('COMPLETE • CLOSED ON VIN'), findsNWidgets(2));
    expect(find.text('1 incomplete • 2 complete'), findsOneWidget);

    // Filter to Incomplete (1) only
    await tester.tap(find.byKey(const ValueKey('filter_incomplete_recalls_chip')));
    await tester.pumpAndSettle();
    expect(find.text('NHTSA #25V347000'), findsOneWidget);
    expect(find.text('NHTSA #24V100000'), findsNothing);

    // Filter to Complete (2) only
    await tester.tap(find.byKey(const ValueKey('filter_complete_recalls_chip')));
    await tester.pumpAndSettle();
    expect(find.text('NHTSA #25V347000'), findsNothing);
    expect(find.text('NHTSA #24V100000'), findsOneWidget);
    expect(find.text('NHTSA #23V200000'), findsOneWidget);

    // Switch back to All (3) and click "Mark Complete" on 25V347000
    await tester.tap(find.byKey(const ValueKey('filter_all_recalls_chip')));
    await tester.pumpAndSettle();
    final markCompleteBtn =
        find.byKey(const ValueKey('toggle_recall_status_25V347000'));
    await tester.ensureVisible(markCompleteBtn);
    await tester.tap(markCompleteBtn);
    await tester.pumpAndSettle();

    // Counts immediately update to 0 Incomplete + 3 Complete!
    expect(find.text('0 INCOMPLETE RECALLS • 3 COMPLETE'), findsOneWidget);
    expect(find.text('0 Incomplete (Open)'), findsOneWidget);
    expect(find.text('3 Complete (Closed)'), findsOneWidget);
    expect(find.text('0 incomplete • 3 complete'), findsOneWidget);

    NhtsaRecallService.mockCheckHandler = null;
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'F-150 search parses live DealerOn string-typed Length fields, resolves F-150 across Make/Model/Notes, and returns all 105+ matching F-150s instead of 0',
      () async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    // 1. Real prestonmotor.com DealerOn VehicleCard payload where "Length": "227.7" is a JSON String
    final liveF150RegularCabCard = <String, dynamic>{
      'VehicleVin': '1FTMF1KP4TKD16220',
      'VehicleStockNumber': 'K60110',
      'VehicleYear': '2026',
      'VehicleMake': 'Ford',
      'VehicleModel': 'F-150',
      'VehicleTrim': 'XL',
      'VehicleName': '2026 Ford F-150 XL',
      'VehicleBodyStyle': 'Regular Cab Pickup',
      'VehicleCondition': 'New',
      'VehicleInternetPrice': '41290',
      'VehicleMsrp': '44185',
      'VehicleMileage': '8',
      'Length': '227.7',
      'VehicleLocationLabel': 'Preston Ford of Hurlock',
      'DealerLocatedAtCity': 'Hurlock',
      'DealerLocatedAtState': 'MD',
      'VehicleDriveTrain': '4WD',
      'VehicleEngine': '2.7L V6 EcoBoost',
      'ExteriorColorLabel': 'Oxford White',
      'InteriorColorLabel': 'Medium Dark Slate',
      'VehicleComments': '2026 Ford F-150 XL Regular Cab 4x4 141WB 8ft Box.',
    };

    final parsedCard =
        LocalScoutEngine.parseVehicleCardForTest(liveF150RegularCabCard);
    expect(parsedCard, isNotNull);
    expect(parsedCard!['vin'], '1FTMF1KP4TKD16220');
    expect(parsedCard['make'], 'Ford');
    expect(parsedCard['model'], 'F-150');
    expect(parsedCard['year'], 2026);
    expect(parsedCard['price'], 41290.0);
    expect(parsedCard['vehicleLength'], 227.7);
    expect(parsedCard['bedLength'], "8'");

    // 2. Verify F-150 input variations (in Model, Make, or Notes) all resolve to Make=Ford, Model=F-150
    for (final rawInput in <Map<String, dynamic>>[
      {'make': 'Ford', 'model': 'F-150'},
      {'make': 'ford', 'model': 'F150'},
      {'make': '', 'model': 'F-150'},
      {'make': 'F-150', 'model': ''},
      {'make': 'Ford F-150', 'model': ''},
      {'make': '', 'model': '', 'notes': 'F-150'},
    ]) {
      final norm = NaturalLanguageVehicleParser.parseCriteriaMap(rawInput);
      expect(norm['make'], 'Ford', reason: 'Failed make for $rawInput');
      expect(norm['model'], 'F-150', reason: 'Failed model for $rawInput');
    }

    // 3. Bed-length facet & comparison normalization handles both '6.5' (chip) and "6.5'" (parser)
    expect(
      NaturalLanguageVehicleParser.bedLengthToCosmosFacetValues('6.5'),
      equals(const ["6-1/2' Box"]),
    );
    expect(
      NaturalLanguageVehicleParser.bedLengthToCosmosFacetValues("6.5'"),
      equals(const ["6-1/2' Box"]),
    );

    // 4. Searching for "F-150" across 105 live-format F-150s returns all 105 matches (never 0, never capped at 30)
    final stores = const [
      'Preston Ford of Hurlock',
      'Preston Ford of Denton',
      'Preston Ford of Keller',
      'Preston Ford West',
      'Boulevard Ford of Millsboro',
      'Boulevard Ford of Lewes',
    ];
    final trims = const ['XL', 'STX', 'XLT', 'Lariat', 'King Ranch', 'Platinum'];
    final live105F150Cards = List<Map<String, dynamic>>.generate(105, (i) {
      final vinSuffix = (100000 + i).toString();
      final card = <String, dynamic>{
        'VehicleVin': '1FTFW3L87TK$vinSuffix',
        'VehicleStockNumber': 'F${6000 + i}',
        'VehicleYear': 2025 + (i % 2),
        'VehicleMake': 'Ford',
        'VehicleModel': 'F-150',
        'VehicleTrim': trims[i % trims.length],
        'VehicleName':
            '${2025 + (i % 2)} Ford F-150 ${trims[i % trims.length]}',
        'VehicleBodyStyle': 'SuperCrew',
        'VehicleCondition': i < 85 ? 'New' : 'Pre-Owned',
        'VehicleInternetPrice': '${43500 + (i * 250)}',
        'VehicleMsrp': '${46500 + (i * 250)}',
        'VehicleMileage': i < 85 ? '12' : '${18400 + i * 100}',
        'Length': i % 3 == 0 ? '243.5' : '231.7',
        'VehicleLocationLabel': stores[i % stores.length],
        'DealerLocatedAtCity': 'Hurlock',
        'DealerLocatedAtState': 'MD',
        'VehicleDriveTrain': '4WD',
        'ExteriorColorLabel': i % 2 == 0 ? 'Oxford White' : 'Carbonized Gray',
      };
      return LocalScoutEngine.parseVehicleCardForTest(card)!;
    });

    final created = await LocalScoutEngine.createGuest(
      name: 'F-150 Shopper',
      make: '',
      model: 'F-150',
      mockCandidatesOverride: live105F150Cards,
    );

    expect(created.guest.make, 'Ford');
    expect(created.guest.model, 'F-150');
    expect(created.matchesFound, 105);
    expect(created.guest.matchCount, 105);

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'HomeIntakeScreen ("Guest & Vehicle" input page) exposes Number of Doors field and shows live Doors preview chip',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1100);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeIntakeScreen(
            status: const SystemStatus(geminiConfigured: true),
            onGuestCreated: () {},
            onOpenGuestMatches: (_) {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final specsDropdown = find.byKey(const ValueKey('dropdown_vehicle_specs'));
    expect(specsDropdown, findsOneWidget);
    expect(find.byKey(const ValueKey('number_of_doors_field')), findsNothing);

    await tester.tap(specsDropdown);
    await tester.pumpAndSettle();

    final doorsField = find.byKey(const ValueKey('number_of_doors_field'));
    expect(doorsField, findsOneWidget);
    expect(find.text('Number of Doors'), findsOneWidget);
    expect(find.text('Any Doors'), findsOneWidget);

    // Open dropdown and select "2 Doors"
    await tester.tap(doorsField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 Doors').last);
    await tester.pumpAndSettle();

    final summaryBox =
        find.byKey(const ValueKey('parsed_natural_language_summary'));
    expect(summaryBox, findsOneWidget);
    expect(
      find.descendant(of: summaryBox, matching: find.text('Doors: 2 Doors')),
      findsOneWidget,
    );

    LocalScoutEngine.resetForTest();
  });

  test(
      'Number of Doors accurately filters 2-Door vs 4-Door vehicles (including Bronco E6A/E7B with "2-door Intelligent Access" and F-150 Regular Cab vs SuperCrew)',
      () async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    final bronco2Door = LocalScoutEngine.parseVehicleCardForTest({
      'VehicleVin': '1FMDE6AH5TLB91567',
      'VehicleModelCode': 'E6A',
      'VehicleYear': '2026',
      'VehicleMake': 'Ford',
      'VehicleModel': 'Bronco',
      'VehicleTrim': 'Base',
      'VehicleName': '2026 Ford Bronco Base',
      'VehicleBodyStyle': 'Sport Utility',
      'VehicleBodyType': 'SUV',
      'VehicleCondition': 'New',
      'VehicleInternetPrice': '41500',
      'Length': '173.7',
      'VehicleLocationLabel': 'Preston Ford of Hurlock',
    })!;

    // Real 4-Door Bronco Big Bend whose Equipment Group 222A mentions "2-door Intelligent Access"
    final bronco4Door = LocalScoutEngine.parseVehicleCardForTest({
      'VehicleVin': '1FMDE7BHXTLB59525',
      'VehicleModelCode': 'E7B',
      'VehicleYear': '2026',
      'VehicleMake': 'Ford',
      'VehicleModel': 'Bronco',
      'VehicleTrim': 'Big Bend',
      'VehicleName': '2026 Ford Bronco Big Bend',
      'VehicleBodyStyle': 'Sport Utility',
      'VehicleBodyType': 'SUV',
      'VehicleCondition': 'New',
      'VehicleInternetPrice': '46900',
      'Length': '189.4',
      'VehicleLocationLabel': 'Preston Ford Aberdeen',
      'VehicleComments':
          'Includes Equipment Group 222A, 2-door Intelligent Access, dual-zone climate control.',
    })!;

    final f150RegCab2Door = LocalScoutEngine.parseVehicleCardForTest({
      'VehicleVin': '1FTMF1KP4TKD16220',
      'VehicleYear': '2026',
      'VehicleMake': 'Ford',
      'VehicleModel': 'F-150',
      'VehicleTrim': 'XL',
      'VehicleName': '2026 Ford F-150 XL',
      'VehicleBodyStyle': 'Regular Cab Pickup',
      'VehicleCondition': 'New',
      'VehicleInternetPrice': '41290',
      'Length': '227.7',
      'VehicleLocationLabel': 'Boulevard Ford of Millsboro',
    })!;

    final f150SuperCrew4Door = LocalScoutEngine.parseVehicleCardForTest({
      'VehicleVin': '1FTFW3L87TKE99999',
      'VehicleYear': '2026',
      'VehicleMake': 'Ford',
      'VehicleModel': 'F-150',
      'VehicleTrim': 'XLT',
      'VehicleName': '2026 Ford F-150 XLT',
      'VehicleBodyStyle': 'SuperCrew',
      'VehicleCondition': 'New',
      'VehicleInternetPrice': '52400',
      'Length': '231.7',
      'VehicleLocationLabel': 'Preston Ford of Denton',
    })!;

    expect(bronco2Door['doors'], '2');
    expect(bronco4Door['doors'], '4');
    expect(f150RegCab2Door['doors'], '2');
    expect(f150SuperCrew4Door['doors'], '4');

    final inventory = [
      bronco2Door,
      bronco4Door,
      f150RegCab2Door,
      f150SuperCrew4Door,
    ];

    // Guest looking specifically for a 2-Door Ford Bronco -> matches ONLY 1FMDE6AH5TLB91567
    final twoDoorBroncoRes = await LocalScoutEngine.createGuest(
      name: 'Alex Carter',
      make: 'Ford',
      model: 'Bronco',
      doors: '2',
      mockCandidatesOverride: inventory,
    );
    expect(twoDoorBroncoRes.guest.doors, '2');
    expect(twoDoorBroncoRes.guest.targetVehicleLabel, 'Ford Bronco • 2 Doors');
    expect(twoDoorBroncoRes.matchesFound, 1);

    final twoDoorMatches = await LocalScoutEngine.getGuestWithMatches(
      twoDoorBroncoRes.guest.id,
    );
    expect(twoDoorMatches.matches.single.vin, '1FMDE6AH5TLB91567');
    expect(
      twoDoorMatches.matches.single.matchedFeatures,
      contains('2 Doors Configuration'),
    );

    // Updating the search to 4 Doors -> switches match to 1FMDE7BHXTLB59525
    final updatedFourDoor = await LocalScoutEngine.updateVehicleTargetOnGuest(
      guestId: twoDoorBroncoRes.guest.id,
      targetId: twoDoorBroncoRes.guest.effectiveTargets.first.id,
      make: 'Ford',
      model: 'Bronco',
      doors: '4',
      mockCandidatesOverride: inventory,
    );
    expect(updatedFourDoor.guest.doors, '4');
    expect(updatedFourDoor.matches.length, 1);
    expect(updatedFourDoor.matches.single.vin, '1FMDE7BHXTLB59525');

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'Search page places secondary elements under clean dropdowns to reduce clutter, supports Brand & Condition dropdowns, and toggles Expand/Collapse All with live summary badges',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1100);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeIntakeScreen(
            status: const SystemStatus(geminiConfigured: true),
            onGuestCreated: () {},
            onOpenGuestMatches: (_) {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Core quick-search controls are visible immediately
    expect(find.text('Quick Guest & Vehicle Search'), findsOneWidget);
    expect(find.byKey(const ValueKey('condition_dropdown_field')), findsOneWidget);
    expect(find.byKey(const ValueKey('make_brand_dropdown_button')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('natural_language_search_input')),
      findsOneWidget,
    );

    // 2. Secondary clutter-heavy sections are tucked neatly under collapsed dropdowns
    expect(find.byKey(const ValueKey('dropdown_guest_contact')), findsOneWidget);
    expect(find.byKey(const ValueKey('dropdown_vehicle_specs')), findsOneWidget);
    expect(find.byKey(const ValueKey('dropdown_exterior_colors')), findsOneWidget);
    expect(find.byKey(const ValueKey('dropdown_features')), findsOneWidget);

    expect(find.text('Phone (Optional)'), findsNothing);
    expect(find.text('Trim / Cab / Series'), findsNothing);
    expect(find.byKey(const ValueKey('drivetrain_dropdown_field')), findsNothing);
    expect(find.byKey(const ValueKey('bed_length_dropdown_field')), findsNothing);
    expect(
      find.byKey(const ValueKey('multi_exterior_color_selector')),
      findsNothing,
    );
    expect(find.text('Leather Seats'), findsNothing);

    // 3. Quick Brand dropdown menu populates Make without 8-chip clutter
    await tester.tap(find.byKey(const ValueKey('make_brand_dropdown_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lincoln').last);
    await tester.pumpAndSettle();
    expect(find.text('Lincoln'), findsOneWidget);

    // 4. Expand All opens every collapsible dropdown; selections remain visible on header badges after Collapse All
    await tester.tap(find.byKey(const ValueKey('toggle_all_dropdowns_button')));
    await tester.pumpAndSettle();

    expect(find.text('Collapse All'), findsOneWidget);
    expect(find.text('Phone (Optional)'), findsOneWidget);
    expect(find.text('Trim / Cab / Series'), findsOneWidget);
    expect(find.byKey(const ValueKey('drivetrain_dropdown_field')), findsOneWidget);
    expect(find.byKey(const ValueKey('bed_length_dropdown_field')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('multi_exterior_color_selector')),
      findsOneWidget,
    );
    expect(find.text('Leather Seats'), findsOneWidget);

    // Select a feature & drivetrain, then Collapse All -> clutter disappears while live summary badges remain!
    await tester.ensureVisible(find.text('Leather Seats'));
    await tester.tap(find.text('Leather Seats'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('drivetrain_dropdown_field')),
    );
    await tester.tap(find.byKey(const ValueKey('drivetrain_dropdown_field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AWD').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.byKey(const ValueKey('toggle_all_dropdowns_button')),
    );
    await tester.tap(find.byKey(const ValueKey('toggle_all_dropdowns_button')));
    await tester.pumpAndSettle();

    expect(find.text('Expand All'), findsOneWidget);
    expect(find.text('Phone (Optional)'), findsNothing);
    expect(find.text('1 selected: Leather Seats'), findsOneWidget);
    expect(find.text('AWD'), findsOneWidget);

    LocalScoutEngine.resetForTest();
  });

  testWidgets(
      'Specific vehicles can be marked as Selected Candidates, filtered in GuestMatchesScreen, toggled in MatchDetailScreen, badged on GuestListScreen, and preserved across re-scans & cloud sync',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    final mockInventory = <Map<String, dynamic>>[
      {
        'vin': '1FTFW3L87TKA90001',
        'stockNumber': 'S9001',
        'title': '2026 Ford F-150 XLT',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 51500.0,
        'location': 'Preston Ford of Hurlock',
        'drivetrain': '4WD',
        'exteriorColor': 'Oxford White',
      },
      {
        'vin': '1FTFW5L89TKA90002',
        'stockNumber': 'S9002',
        'title': '2026 Ford F-150 Lariat',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'Lariat',
        'condition': 'New',
        'price': 58900.0,
        'location': 'Boulevard Ford of Millsboro',
        'drivetrain': '4WD',
        'exteriorColor': 'Antimatter Blue',
      },
    ];

    final created = await LocalScoutEngine.createGuest(
      name: 'Jordan Vance',
      make: 'Ford',
      model: 'F-150',
      mockCandidatesOverride: mockInventory,
    );
    expect(created.matchesFound, 2);
    expect(created.guest.selectedCandidateCount, 0);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1700);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // 1. Open GuestMatchesScreen and mark the Lariat (1FTFW5L89TKA90002) as a Selected Candidate
    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: created.guest.id,
          onDataChanged: () {},
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('All Matches (2)'), findsOneWidget);
    expect(find.text('Selected Candidates (0)'), findsOneWidget);
    expect(find.text('SELECTED CANDIDATE'), findsNothing);

    final lariatToggle = find.byKey(
      const ValueKey('toggle_selected_candidate_1FTFW5L89TKA90002'),
    );
    await tester.ensureVisible(lariatToggle);
    await tester.tap(lariatToggle);
    await tester.pumpAndSettle();

    expect(find.text('Selected Candidates (1)'), findsOneWidget);
    expect(find.text('SELECTED CANDIDATE'), findsOneWidget);
    expect(find.text('Selected Candidate'), findsOneWidget);

    // 2. Filter to Selected Candidates (1) -> shows ONLY the Lariat and hides the XLT
    await tester.ensureVisible(
      find.byKey(const ValueKey('filter_selected_candidates_chip')),
    );
    await tester.tap(
      find.byKey(const ValueKey('filter_selected_candidates_chip')),
    );
    await tester.pumpAndSettle();

    expect(find.text('2026 Ford F-150 Lariat'), findsOneWidget);
    expect(find.text('2026 Ford F-150 XLT'), findsNothing);

    // Switch back to All Matches (2)
    await tester.tap(find.byKey(const ValueKey('filter_all_matches_chip')));
    await tester.pumpAndSettle();
    expect(find.text('2026 Ford F-150 XLT'), findsOneWidget);
    expect(find.text('2026 Ford F-150 Lariat'), findsOneWidget);

    // 3. Re-running live search preserves Selected Candidate status on 1FTFW5L89TKA90002!
    final rescanned = await LocalScoutEngine.runSearchForSingleGuest(
      created.guest.id,
      mockCandidatesOverride: mockInventory,
    );
    expect(rescanned.guest.selectedCandidateCount, 1);
    final lariatAfterRescan = rescanned.matches.firstWhere(
      (m) => m.vin == '1FTFW5L89TKA90002',
    );
    final xltAfterRescan = rescanned.matches.firstWhere(
      (m) => m.vin == '1FTFW3L87TKA90001',
    );
    expect(lariatAfterRescan.isSelectedCandidate, isTrue);
    expect(xltAfterRescan.isSelectedCandidate, isFalse);

    // 4. MatchDetailScreen also allows marking/unmarking a vehicle as a Selected Candidate
    await tester.pumpWidget(
      MaterialApp(
        home: MatchDetailScreen(
          match: xltAfterRescan,
          guest: rescanned.guest,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Mark as Selected Candidate'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('detail_toggle_selected_candidate')),
    );
    await tester.pumpAndSettle();

    expect(find.text('SELECTED CANDIDATE'), findsOneWidget);
    expect(find.text('Selected Candidate'), findsOneWidget);

    // 5. GuestListScreen displays "2 Selected" badge for Jordan Vance
    final allGuests = await LocalScoutEngine.getAllGuests();
    expect(allGuests.single.selectedCandidateCount, 2);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GuestListScreen(
            guests: allGuests,
            isLoading: false,
            onRefresh: () {},
            onSelectGuest: (_) {},
            onSwitchToIntake: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(
        ValueKey('guest_selected_candidates_badge_${created.guest.id}'),
      ),
      findsOneWidget,
    );
    expect(find.text('2 Selected'), findsOneWidget);

    // Drain any auto-save debounce timer
    await tester.pump(const Duration(seconds: 1));

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'GuestMatchesScreen renders Marked Vehicles dropdown showing marked vehicles, opens match details on tap, and supports unmarking inside dropdown',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    final mockInventory = <Map<String, dynamic>>[
      {
        'vin': '5LM5J7XC6RGL11111',
        'stockNumber': 'L1111',
        'title': '2024 Lincoln Nautilus Reserve',
        'year': 2024,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Reserve',
        'condition': 'Pre-Owned',
        'price': 47990.0,
        'location': 'Preston Lincoln',
        'drivetrain': 'AWD',
        'exteriorColor': 'White Platinum',
      },
      {
        'vin': '5LM5J9XC8RGL22222',
        'stockNumber': 'L2222',
        'title': '2024 Lincoln Nautilus Black Label',
        'year': 2024,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Black Label',
        'condition': 'Pre-Owned',
        'price': 56490.0,
        'location': 'Boulevard Lincoln of Lewes',
        'drivetrain': 'AWD',
        'exteriorColor': 'Infinite Black',
      },
    ];

    final created = await LocalScoutEngine.createGuest(
      name: 'Taylor Brooks',
      make: 'Lincoln',
      model: 'Nautilus',
      mockCandidatesOverride: mockInventory,
    );

    VehicleMatch? tappedFromDropdown;
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1700);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: created.guest.id,
          onDataChanged: () {},
          onSelectMatch: (match, _) {
            tappedFromDropdown = match;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Marked Vehicles dropdown starts collapsed showing "0 Marked"
    final dropdownToggle =
        find.byKey(const ValueKey('marked_vehicles_dropdown_toggle'));
    expect(dropdownToggle, findsOneWidget);
    expect(find.text('Marked Vehicles'), findsOneWidget);
    expect(find.text('0 Marked'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('marked_vehicles_dropdown_list')),
      findsNothing,
    );

    // 2. Mark the Black Label (5LM5J9XC8RGL22222) -> dropdown header immediately updates to "1 Marked"
    await tester.tap(
      find.byKey(const ValueKey('toggle_selected_candidate_5LM5J9XC8RGL22222')),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 Marked'), findsOneWidget);

    // 3. Open the Marked Vehicles dropdown -> displays ONLY the marked Black Label inside marked_vehicles_dropdown_list
    await tester.tap(dropdownToggle);
    await tester.pumpAndSettle();

    final dropdownList =
        find.byKey(const ValueKey('marked_vehicles_dropdown_list'));
    expect(dropdownList, findsOneWidget);
    expect(find.text('Hide Marked'), findsOneWidget);
    expect(
      find.descendant(
        of: dropdownList,
        matching: find.text('2024 Lincoln Nautilus Black Label'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: dropdownList,
        matching: find.text('2024 Lincoln Nautilus Reserve'),
      ),
      findsNothing,
    );

    // 4. Tapping the marked vehicle row inside the dropdown invokes onSelectMatch
    await tester.tap(
      find.byKey(const ValueKey('marked_dropdown_item_5LM5J9XC8RGL22222')),
    );
    await tester.pumpAndSettle();
    expect(tappedFromDropdown?.vin, '5LM5J9XC8RGL22222');

    // 5. Tapping the star button inside the Marked Vehicles dropdown unmarks it -> updates to "0 Marked"
    await tester.tap(
      find.byKey(const ValueKey('unmark_dropdown_button_5LM5J9XC8RGL22222')),
    );
    await tester.pumpAndSettle();
    expect(find.text('0 Marked'), findsOneWidget);
    expect(
      find.textContaining('No marked vehicles yet for Taylor Brooks'),
      findsOneWidget,
    );

    // Drain auto-save debounce timer
    await tester.pump(const Duration(seconds: 1));

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'scan2026NautilusHybridsRecallFree filters strictly to 2026 Lincoln Nautilus Hybrids and excludes VINs with active/incomplete recalls',
      () async {
    LocalScoutEngine.resetForTest();

    final mockInventory = <Map<String, dynamic>>[
      // 1. Clean 2026 Lincoln Nautilus Hybrid (0 active recalls) -> MUST INCLUDE
      {
        'vin': '5LMPJ9J41TJ069532',
        'stockNumber': 'GDX532',
        'title': '2026 Lincoln Nautilus Black Label',
        'year': 2026,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Black Label',
        'condition': 'New',
        'price': 82504.0,
        'location': 'Boulevard Lincoln (Millsboro, DE)',
        'drivetrain': 'AWD',
        'engine': '4 Cylinder Engine',
        'fuelType': 'Gas/Electric Hybrid',
        'exteriorColor': 'Diamond Red',
      },
      // 2. 2026 Lincoln Nautilus Hybrid WITH active open recall 26V688000 / 26S75 -> MUST EXCLUDE
      {
        'vin': '5LMPJ8K40TJ031668',
        'stockNumber': 'LM26065',
        'title': '2026 Lincoln Nautilus Reserve',
        'year': 2026,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Reserve',
        'condition': 'New',
        'price': 65989.0,
        'location': 'Boulevard Lincoln (Millsboro, DE)',
        'drivetrain': 'AWD',
        'engine': '2.0L GTDI FHEV',
        'fuelType': 'Gas/Electric Hybrid',
      },
      // 3. Non-Hybrid 2026 Lincoln Nautilus (Gasoline only) -> MUST IGNORE
      {
        'vin': '5LMPJ8KA1TJ057119',
        'stockNumber': 'GDX554',
        'title': '2026 Lincoln Nautilus Reserve',
        'year': 2026,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Reserve',
        'condition': 'New',
        'price': 62439.0,
        'location': 'Boulevard Lincoln (Millsboro, DE)',
        'drivetrain': 'AWD',
        'engine': '4 Cylinder Engine',
        'fuelType': 'Gasoline Fuel',
      },
      // 4. 2024 Pre-Owned Lincoln Nautilus Hybrid -> MUST IGNORE (not 2026)
      {
        'vin': '5LMPJ8K4XRJ816904',
        'stockNumber': 'H260930A',
        'title': '2024 Lincoln Nautilus Reserve',
        'year': 2024,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Reserve',
        'condition': 'Used',
        'price': 43600.0,
        'location': 'Preston Ford Hurlock, MD',
        'drivetrain': 'AWD',
        'fuelType': 'Gas/Electric Hybrid',
      },
    ];

    final sharedModelRecalls = <NhtsaRecallCampaign>[
      const NhtsaRecallCampaign(
        campaignNumber: '26V688000',
        oemRecallNumber: '26S75',
        manufacturer: 'Ford Motor Company',
        component: 'POWER TRAIN:AUTOMATIC TRANSMISSION',
        reportDate: 'Oct 20, 2026',
        reportIsoDate: '2026-10-20',
        summary:
            '2026-2027 Nautilus Hybrid Integrated Park Module (IPM) recall.',
        remedy:
            'Dealers will replace the Integrated Park Module. Ford recall number is 26S75.',
        remedyAvailable: false,
      ),
    ];

    final scan = await NhtsaRecallService.scan2026NautilusHybridsRecallFree(
      nautilusInventory: mockInventory,
      mockSharedModelRecalls: sharedModelRecalls,
      mockPerVinInspector: (vin) async {
        if (vin == '5LMPJ8KA1TJ057119') {
          return (
            vehicle: DecodedVinVehicle(
              vin: vin,
              year: 2026,
              make: 'Lincoln',
              model: 'Nautilus',
              trim: 'Reserve',
              fuelType: 'Gasoline',
              displacementL: '2.0',
            ),
            openCheck: const VinOpenRecallLookup(
              verified: true,
              openRecallCount: 0,
            ),
          );
        }
        if (vin == '5LMPJ8K40TJ031668') {
          return (
            vehicle: DecodedVinVehicle(
              vin: vin,
              year: 2026,
              make: 'Lincoln',
              model: 'Nautilus',
              trim: 'Reserve',
              fuelType: 'Gasoline • Strong HEV (Hybrid Electric Vehicle)',
              displacementL: '2.0',
            ),
            openCheck: const VinOpenRecallLookup(
              verified: true,
              openRecallCount: 1,
              openRecalls: [
                VinOpenRecallRecord(
                  recallDate: '10/26/2026',
                  recallType: 'Safety',
                  nhtsaPrefix: '26V688',
                  oemRecallNumber: '26S75',
                  description:
                      'PARK LOCK ACTUATOR REPLACEMENT AND SOBDMC UPDATE',
                  statusText: 'Remedy Not Available',
                ),
              ],
            ),
          );
        }
        return (
          vehicle: DecodedVinVehicle(
            vin: vin,
            year: 2026,
            make: 'Lincoln',
            model: 'Nautilus',
            trim: 'Black Label',
            fuelType: 'Gasoline • Strong HEV (Hybrid Electric Vehicle)',
            displacementL: '2.0',
          ),
          openCheck: const VinOpenRecallLookup(
            verified: true,
            openRecallCount: 0,
          ),
        );
      },
    );

    expect(scan.total2026NautilusInStock, 3);
    expect(scan.totalHybridsInStock, 2);
    expect(scan.recallFreeCount, 1);
    expect(scan.excludedActiveRecallCount, 1);
    expect(scan.recallFreeVehicles.single.vin, '5LMPJ9J41TJ069532');
    expect(scan.recallFreeVehicles.single.stockNumber, 'GDX532');
    expect(
      scan.recallFreeVehicles.single.title,
      '2026 Lincoln Nautilus Black Label Hybrid',
    );
    expect(scan.excludedActiveRecallVins.single.vin, '5LMPJ8K40TJ031668');
  });

  testWidgets(
      'VinRecallScreen displays dedicated 2026 Lincoln Nautilus Hybrid recall-free section and inspects clean VIN on tap',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'recallChecks': [],
      'settings': {'calendarPromptDismissed': true},
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    NhtsaRecallService.mockNautilusHybridScanHandler =
        ({bool forceRefresh = false}) async {
      return const NautilusHybridRecallScanResult(
        checkedAt: '2026-11-25T15:30:00Z',
        agentMode: 'gemini-url-context (gemini-2.5-flash)',
        nhtsaReferenceUrl: 'https://www.nhtsa.gov/recalls',
        total2026NautilusInStock: 13,
        totalHybridsInStock: 9,
        recallFreeCount: 1,
        excludedActiveRecallCount: 8,
        geminiSummary:
            'Gemini cross-referenced all 9 in-stock 2026 Lincoln Nautilus Hybrid VINs on prestonmotor.com against www.nhtsa.gov/recalls: 1 vehicle has 0 active/incomplete recalls.',
        recallFreeVehicles: [
          RecallFreeNautilusHybridVehicle(
            vin: '5LMPJ9J41TJ069532',
            stockNumber: 'GDX532',
            title: '2026 Lincoln Nautilus Black Label Hybrid',
            trim: 'Black Label',
            condition: 'New',
            price: 82504,
            location: 'Boulevard Lincoln (Millsboro, DE)',
            drivetrain: 'AWD',
            engine: '2.0L Turbo Hybrid (FHEV)',
            geminiVerificationNote:
                'Confirmed 0 active/incomplete recalls on www.nhtsa.gov/recalls — ready for delivery.',
          ),
        ],
        excludedActiveRecallVins: [
          ExcludedNautilusHybridSummary(
            vin: '5LMPJ8K40TJ031668',
            stockNumber: 'LM26065',
            title: '2026 Lincoln Nautilus Reserve',
            trim: 'Reserve',
            incompleteCount: 1,
            activeCampaigns: ['26V688000 (OEM 26S75)'],
          ),
        ],
      );
    };

    NhtsaRecallService.mockCheckHandler = (vin) async {
      return VinRecallCheckResult(
        id: 'recall-nautilus-clean',
        vin: vin,
        nhtsaUrl: 'https://www.nhtsa.gov/recalls?vin=$vin',
        checkedAt: '2026-11-25T15:31:00Z',
        agentMode: 'gemini (gemini-2.5-flash)',
        vehicleTitle: '2026 Lincoln Nautilus Black Label',
        vehicle: DecodedVinVehicle(
          vin: vin,
          year: 2026,
          make: 'Lincoln',
          model: 'Nautilus',
          trim: 'Black Label',
          fuelType: 'Gasoline • Strong HEV (Hybrid Electric Vehicle)',
        ),
        hasRecalls: false,
        recallCount: 0,
        incompleteCount: 0,
        completeCount: 3,
        verdictHeadline:
            '0 Incomplete Recalls • 3 Complete Recalls for 2026 Lincoln Nautilus Black Label',
        geminiSummary: '0 active recalls remain on VIN $vin.',
        recommendedAction: 'Ready for guest delivery.',
      );
    };

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: VinRecallScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('nautilus_hybrid_recall_free_section')),
      findsOneWidget,
    );
    expect(
      find.text('2026 Lincoln Nautilus Hybrid — In-Stock Without Active Recall'),
      findsOneWidget,
    );
    expect(find.text('1 Recall-Free Ready'), findsOneWidget);
    expect(
      find.text('9 Hybrids Scanned on prestonmotor.com'),
      findsOneWidget,
    );
    expect(
      find.text('2026 Lincoln Nautilus Black Label Hybrid'),
      findsOneWidget,
    );
    expect(find.text('0 ACTIVE RECALLS • READY'), findsOneWidget);

    // Expand excluded active-recall hybrids
    await tester.tap(
      find.byKey(const ValueKey('toggle_excluded_nautilus_hybrids_button')),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Excluded: 26V688000 (OEM 26S75)'),
      findsOneWidget,
    );

    // Tap "Inspect Full Recall Report" on the recall-free Nautilus Hybrid
    final inspectBtn =
        find.byKey(const ValueKey('inspect_nautilus_vin_5LMPJ9J41TJ069532'));
    await tester.ensureVisible(inspectBtn);
    await tester.tap(inspectBtn);
    await tester.pumpAndSettle();

    expect(
      find.text(
        '0 Incomplete Recalls • 3 Complete Recalls for 2026 Lincoln Nautilus Black Label',
      ),
      findsOneWidget,
    );

    NhtsaRecallService.mockNautilusHybridScanHandler = null;
    NhtsaRecallService.mockCheckHandler = null;
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'DocumentEquivalentService ranks closest equivalent vehicles across prestonmotor.com even when no identical vehicle exists',
      () async {
    const docText =
        'Competitor Quote: 2026 Subaru Outback Touring XT AWD (\$44,500) with Leather Seats, Sunroof/Moonroof, Heated Seats, Apple CarPlay.';
    final doc = PickedDocumentFile(
      fileName: 'subaru_outback_quote.txt',
      mimeType: 'text/plain',
      sizeBytes: docText.length,
      base64Data: base64Encode(utf8.encode(docText)),
    );

    final mockCatalog = <Map<String, dynamic>>[
      // Cross-brand midsize AWD SUV equivalent at similar price & luxury trim -> MUST RANK #1
      {
        'vin': 'JM3KJHAA0T1100001',
        'stockNumber': 'MZ2601',
        'title': '2026 Mazda CX-70 Turbo Premium AWD',
        'year': 2026,
        'make': 'Mazda',
        'model': 'CX-70',
        'trim': 'Turbo Premium',
        'condition': 'New',
        'price': 45200.0,
        'location': 'Preston Mazda (Hurlock, MD)',
        'drivetrain': 'AWD',
        'engine': '3.3L Turbo',
        'fuelType': 'Gasoline',
        'highlights': [
          'Leather Seats',
          'Sunroof/Moonroof',
          'Heated Seats',
          'Apple CarPlay',
        ],
      },
      // Mismatched body class (Pickup Truck at $72K) -> MUST RANK MUCH LOWER
      {
        'vin': '1FT8W3BT0TED99901',
        'stockNumber': 'FD9901',
        'title': '2026 Ford F-350 Lariat Crew Cab 4WD',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-350',
        'trim': 'Lariat',
        'condition': 'New',
        'price': 74900.0,
        'location': 'Preston Ford Hurlock, MD',
        'drivetrain': '4WD',
        'engine': '6.7L Power Stroke Diesel',
        'fuelType': 'Diesel',
        'highlights': ['Tow Hitch'],
      },
    ];

    final res = await DocumentEquivalentService.findClosestEquivalents(
      document: doc,
      entireCatalog: mockCatalog,
    );

    expect(res.totalInventoryScanned, 2);
    expect(res.equivalents.length, 2);
    expect(res.equivalents.first.vin, 'JM3KJHAA0T1100001');
    expect(
      res.equivalents.first.similarityScore,
      greaterThan(res.equivalents.last.similarityScore),
    );
  });

  testWidgets(
      'HomeIntakeScreen uploads a document, displays Gemini closest equivalent vehicles across prestonmotor.com, and applies specs to form',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();

    DocumentPickerService.mockPickDocumentHandler = () async {
      return PickedDocumentFile(
        fileName: 'window_sticker_highlander_hybrid.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 245760,
        base64Data: base64Encode(utf8.encode('%PDF-1.4 mock window sticker')),
      );
    };

    DocumentEquivalentService.mockSearchHandler = ({
      required PickedDocumentFile document,
      String extraNotes = '',
    }) async {
      return DocumentEquivalentSearchResult(
        fileName: document.fileName,
        mimeType: document.mimeType,
        analyzedAt: '2026-11-25T15:40:00Z',
        agentMode: 'gemini (gemini-2.5-flash)',
        totalInventoryScanned: 3370,
        documentSummary:
            'Window sticker for a 2026 Toyota Grand Highlander Hybrid Limited AWD (\$54,820).',
        overallSummary:
            'Gemini scanned all 3,370 prestonmotor.com vehicles and ranked the closest 3-row Hybrid AWD equivalents.',
        extractedGuestName: 'Elena Vance',
        referenceVehicle: const DocumentExtractedVehicleProfile(
          condition: 'New',
          year: 2026,
          minYear: 2025,
          maxYear: 2027,
          make: 'Toyota',
          model: 'Grand Highlander',
          trim: 'Limited',
          bodyCategory: '3-Row SUV',
          doors: '4',
          drivetrain: 'AWD',
          powertrain: 'Hybrid',
          targetPrice: 54820,
          keyFeatures: ['Leather Seats', '3rd Row Seating'],
        ),
        equivalents: const [
          EquivalentVehicleMatch(
            vin: '5TDAAAB50TS158808',
            stockNumber: 'ET26104',
            title: '2026 Toyota Grand Highlander Limited',
            year: 2026,
            make: 'Toyota',
            model: 'Grand Highlander',
            trim: 'Limited',
            condition: 'New',
            price: 54942,
            location: 'Preston Toyota (Easton, MD)',
            drivetrain: 'AWD',
            fuelType: 'Gas/Electric Hybrid',
            similarityScore: 98,
            matchTier: 'Exact / Near-Identical Match',
            whyEquivalent:
                'Near-identical 2026 Grand Highlander Limited Hybrid AWD in stock at Preston Toyota within \$122 of sticker.',
            matchingHighlights: [
              'Same Toyota Grand Highlander Model',
              'Hybrid Powertrain',
              'AWD Drivetrain',
            ],
            keyDifferences: ['Celestial Silver exterior vs. Wind Chill Pearl'],
          ),
          EquivalentVehicleMatch(
            vin: 'JM3KKDHC0T1409954',
            stockNumber: 'MZ26088',
            title: '2026 Mazda CX-90 S Premium Sport',
            year: 2026,
            make: 'Mazda',
            model: 'CX-90',
            trim: 'S Premium Sport',
            condition: 'New',
            price: 54389,
            location: 'Preston Mazda (Hurlock, MD)',
            drivetrain: 'AWD',
            similarityScore: 92,
            matchTier: 'Closest Cross-Brand Equivalent',
            whyEquivalent:
                'Closest cross-brand 3-row AWD SUV at Preston Mazda priced \$431 below sticker.',
            matchingHighlights: [
              'Direct 3-Row SUV Equivalent (Mazda CX-90)',
              'AWD Drivetrain',
            ],
            keyDifferences: [
              'Mazda CX-90 equivalent to Toyota Grand Highlander',
            ],
          ),
        ],
      );
    };

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeIntakeScreen(
            status: const SystemStatus(geminiConfigured: true),
            onGuestCreated: () {},
            onOpenGuestMatches: (_) {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final uploadBtn =
        find.byKey(const ValueKey('upload_document_equivalents_button'));
    expect(uploadBtn, findsOneWidget);

    await tester.tap(uploadBtn);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('document_equivalents_results_section')),
      findsOneWidget,
    );
    expect(
      find.text('3,370 prestonmotor.com Vehicles Scanned'),
      findsOneWidget,
    );
    expect(find.text('98% Closest Match'), findsOneWidget);
    expect(find.text('92% Closest Match'), findsOneWidget);
    expect(
      find.text('2026 Toyota Grand Highlander Limited'),
      findsOneWidget,
    );
    expect(
      find.text('2026 Mazda CX-90 S Premium Sport'),
      findsOneWidget,
    );
    // Extracted guest name automatically pre-fills blank Guest Full Name field
    expect(find.text('Elena Vance'), findsOneWidget);

    // Tap "Use This Vehicle in Search Form" on the Mazda CX-90 cross-brand equivalent
    final useMazdaBtn =
        find.byKey(const ValueKey('use_equivalent_vehicle_JM3KKDHC0T1409954'));
    await tester.ensureVisible(useMazdaBtn);
    await tester.tap(useMazdaBtn);
    await tester.pumpAndSettle();

    expect(find.text('Mazda'), findsOneWidget);
    expect(find.text('CX-90'), findsOneWidget);

    DocumentPickerService.mockPickDocumentHandler = null;
    DocumentEquivalentService.mockSearchHandler = null;
    LocalScoutEngine.resetForTest();
  });

  testWidgets(
      'Editing a search in GuestMatchesScreen immediately updates Found Matches below to remove vehicles that no longer match',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    final mockInventory = <Map<String, dynamic>>[
      {
        'vin': '1FTEX1CP0TKD11111',
        'stockNumber': 'F1111',
        'title': '2026 Ford F-150 XL',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XL',
        'doors': '2',
        'bedLength': '6.5',
        'condition': 'New',
        'price': 44500.0,
        'location': 'Preston Ford of Hurlock',
        'drivetrain': '4WD',
        'exteriorColor': 'Oxford White',
      },
      {
        'vin': '1FTFW3L80TKD22222',
        'stockNumber': 'F2222',
        'title': '2026 Ford F-150 XLT',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'doors': '4',
        'bedLength': '5.5',
        'condition': 'New',
        'price': 51900.0,
        'location': 'Boulevard Ford of Millsboro',
        'drivetrain': '4WD',
        'exteriorColor': 'Carbonized Gray',
      },
      {
        'vin': '1FTFW5L80TKD33333',
        'stockNumber': 'F3333',
        'title': '2026 Ford F-150 Lariat',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'Lariat',
        'doors': '4',
        'bedLength': '6.5',
        'condition': 'New',
        'price': 61500.0,
        'location': 'Boulevard Ford of Millsboro',
        'drivetrain': '4WD',
        'exteriorColor': 'Agate Black',
      },
    ];

    // 1. Create broad Ford F-150 search under $65,000 -> all 3 vehicles match initially
    final created = await LocalScoutEngine.createGuest(
      name: 'Caleb Mercer',
      make: 'Ford',
      model: 'F-150',
      maxPrice: 65000,
      mockCandidatesOverride: mockInventory,
    );
    expect(created.matchesFound, 3);

    // Mark both XL and XLT as Selected Candidates before editing search
    await LocalScoutEngine.setMatchSelectedCandidate(
      guestId: created.guest.id,
      vin: '1FTEX1CP0TKD11111',
      selected: true,
    );
    await LocalScoutEngine.setMatchSelectedCandidate(
      guestId: created.guest.id,
      vin: '1FTFW3L80TKD22222',
      selected: true,
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: created.guest.id,
          onDataChanged: () {},
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify all 3 vehicles are shown in Found Matches below & 2 Marked
    expect(find.text('Found Matches (3)'), findsOneWidget);
    expect(find.text('2 Marked'), findsOneWidget);
    expect(find.text('2026 Ford F-150 XL'), findsOneWidget);
    expect(find.text('2026 Ford F-150 XLT'), findsOneWidget);
    expect(find.text('2026 Ford F-150 Lariat'), findsOneWidget);

    // 2. Tap "Edit Search" in the UI, narrow Trim to XLT and Max Price to $54,000, and tap Save Changes & Re-Search
    await tester.tap(find.byKey(const ValueKey('appbar_edit_search_button')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('dialog_trim_input')),
      'XLT',
    );
    await tester.enterText(
      find.byKey(const ValueKey('dialog_max_price_input')),
      '54000',
    );
    await tester.tap(find.text('Save Changes & Re-Search'));
    await tester.pumpAndSettle();

    // 3. Verify Found Matches below immediately updates to (1), removing XL and Lariat while preserving XLT + its Selected Candidate star
    expect(find.text('Found Matches (1)'), findsOneWidget);
    expect(find.text('1 Marked'), findsOneWidget);
    expect(find.text('2026 Ford F-150 XLT'), findsOneWidget);
    expect(find.text('2026 Ford F-150 XL'), findsNothing);
    expect(find.text('2026 Ford F-150 Lariat'), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'Cloud sync never resurrects pre-edit vehicles that no longer match an edited search',
      () {
    // Device A holds the OLD snapshot from before the search was edited (2 matches: XL and Lariat)
    final staleCloudSnapshot = <String, dynamic>{
      'schemaVersion': 2,
      'guests': [
        {
          'id': 'guest-edit-sync',
          'name': 'Tessa Lin',
          'make': 'Ford',
          'model': 'F-150',
          'maxPrice': 65000.0,
          'createdAt': '2026-11-27T10:00:00Z',
          'updatedAt': '2026-11-27T10:00:00Z',
          'vehicleTargets': [
            {
              'id': 'guest-edit-sync-primary',
              'make': 'Ford',
              'model': 'F-150',
              'maxPrice': 65000.0,
              'createdAt': '2026-11-27T10:00:00Z',
            }
          ],
        },
      ],
      'deletedGuestIds': <String, String>{},
      'matches': [
        {
          'id': 'm-old-xl',
          'guestId': 'guest-edit-sync',
          'vin': '1FTEX1CP0TKD11111',
          'title': '2026 Ford F-150 XL',
          'make': 'Ford',
          'model': 'F-150',
          'trim': 'XL',
          'price': 44500.0,
          'location': 'Preston Ford of Hurlock',
          'foundAt': '2026-11-27T10:01:00Z',
          'lastSeenAt': '2026-11-27T10:01:00Z',
          'targetId': 'guest-edit-sync-primary',
        },
        {
          'id': 'm-keep-lariat',
          'guestId': 'guest-edit-sync',
          'vin': '1FTFW5L80TKD33333',
          'title': '2026 Ford F-150 Lariat',
          'make': 'Ford',
          'model': 'F-150',
          'trim': 'Lariat',
          'price': 61500.0,
          'location': 'Boulevard Ford of Millsboro',
          'foundAt': '2026-11-27T10:01:00Z',
          'lastSeenAt': '2026-11-27T10:01:00Z',
          'targetId': 'guest-edit-sync-primary',
        },
      ],
    };

    // Device B edited the search at 11:00:00Z to require Lariat trim -> only Lariat remains
    final editedDeviceSnapshot = <String, dynamic>{
      'schemaVersion': 2,
      'guests': [
        {
          'id': 'guest-edit-sync',
          'name': 'Tessa Lin',
          'make': 'Ford',
          'model': 'F-150',
          'trim': 'Lariat',
          'maxPrice': 65000.0,
          'createdAt': '2026-11-27T10:00:00Z',
          'updatedAt': '2026-11-27T11:00:05Z',
          'criteriaUpdatedAt': '2026-11-27T11:00:00Z',
          'vehicleTargets': [
            {
              'id': 'guest-edit-sync-primary',
              'make': 'Ford',
              'model': 'F-150',
              'trim': 'Lariat',
              'maxPrice': 65000.0,
              'createdAt': '2026-11-27T10:00:00Z',
              'criteriaUpdatedAt': '2026-11-27T11:00:00Z',
            }
          ],
        },
      ],
      'deletedGuestIds': <String, String>{},
      'matches': [
        {
          'id': 'm-keep-lariat',
          'guestId': 'guest-edit-sync',
          'vin': '1FTFW5L80TKD33333',
          'title': '2026 Ford F-150 Lariat',
          'make': 'Ford',
          'model': 'F-150',
          'trim': 'Lariat',
          'price': 61500.0,
          'location': 'Boulevard Ford of Millsboro',
          'foundAt': '2026-11-27T10:01:00Z',
          'lastSeenAt': '2026-11-27T11:00:05Z',
          'targetId': 'guest-edit-sync-primary',
        },
      ],
    };

    // Merge in BOTH directions (stale->edited AND edited->stale) — XL must be pruned in both!
    final mergedAtoB = LocalScoutEngine.simulateMultiDeviceCloudMergeForTest(
      deviceASnapshot: staleCloudSnapshot,
      deviceBSnapshot: editedDeviceSnapshot,
    );
    final matchesAtoB = mergedAtoB['matches'] as List<dynamic>;
    expect(matchesAtoB.length, 1);
    expect((matchesAtoB.first as Map)['vin'], '1FTFW5L80TKD33333');

    final mergedBtoA = LocalScoutEngine.simulateMultiDeviceCloudMergeForTest(
      deviceASnapshot: editedDeviceSnapshot,
      deviceBSnapshot: staleCloudSnapshot,
    );
    final matchesBtoA = mergedBtoA['matches'] as List<dynamic>;
    expect(matchesBtoA.length, 1);
    expect((matchesBtoA.first as Map)['vin'], '1FTFW5L80TKD33333');

    LocalScoutEngine.resetForTest();
  });

  test(
      'Vehicles removed from prestonmotor.com are purged from Found Matches across all searches including when 0 vehicles remain',
      () async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    final soldExplorer = <String, dynamic>{
      'vin': '1FMUK8GC0TGA88888',
      'stockNumber': 'E8888',
      'title': '2026 Ford Explorer ST',
      'year': 2026,
      'make': 'Ford',
      'model': 'Explorer',
      'trim': 'ST',
      'condition': 'New',
      'price': 57900.0,
      'location': 'Preston Ford of Hurlock',
      'drivetrain': '4WD',
    };
    final activeExplorer = <String, dynamic>{
      'vin': '1FMUK8DH0TGA99999',
      'stockNumber': 'E9999',
      'title': '2026 Ford ExplorerActive',
      'year': 2026,
      'make': 'Ford',
      'model': 'Explorer',
      'trim': 'Active',
      'condition': 'New',
      'price': 43500.0,
      'location': 'Boulevard Ford of Millsboro',
      'drivetrain': '4WD',
    };

    // Two separate searches both find 1FMUK8GC0TGA88888 initially
    final searchOne = await LocalScoutEngine.createGuest(
      name: 'Hannah Cole',
      make: 'Ford',
      model: 'Explorer',
      maxPrice: 60000,
      mockCandidatesOverride: [soldExplorer, activeExplorer],
    );
    final searchTwo = await LocalScoutEngine.createGuest(
      name: 'Liam Brooks',
      make: 'Ford',
      model: 'Explorer',
      trim: 'ST',
      maxPrice: 62000,
      mockCandidatesOverride: [soldExplorer, activeExplorer],
    );

    expect(searchOne.matchesFound, 2);
    expect(searchTwo.matchesFound, 1);

    // 1. 1FMUK8GC0TGA88888 sells and leaves prestonmotor.com; re-scanning Search 1 purges it from BOTH Search 1 and Search 2!
    final rescanOne = await LocalScoutEngine.runSearchForSingleGuest(
      searchOne.guest.id,
      mockCandidatesOverride: [activeExplorer],
    );
    expect(rescanOne.matches.map((m) => m.vin).toList(), ['1FMUK8DH0TGA99999']);

    final searchTwoAfter =
        await LocalScoutEngine.getGuestWithMatches(searchTwo.guest.id);
    expect(searchTwoAfter.matches, isEmpty);
    expect(searchTwoAfter.guest.matchCount, 0);

    // 2. Remaining vehicle 1FMUK8DH0TGA99999 also sells (0 vehicles remain on website) -> Search 1 drops to 0!
    final rescanZeroLeft = await LocalScoutEngine.runSearchForSingleGuest(
      searchOne.guest.id,
      mockCandidatesOverride: const <Map<String, dynamic>>[],
    );
    expect(rescanZeroLeft.matches, isEmpty);
    expect(rescanZeroLeft.guest.matchCount, 0);

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'Opening GuestMatchesScreen automatically verifies live website inventory and removes vehicles no longer on prestonmotor.com',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    final unitStillInStock = <String, dynamic>{
      'vin': '5LM5J7XC0TGL10101',
      'stockNumber': 'L1010',
      'title': '2026 Lincoln Nautilus Premiere',
      'year': 2026,
      'make': 'Lincoln',
      'model': 'Nautilus',
      'trim': 'Premiere',
      'condition': 'New',
      'price': 53900.0,
      'location': 'Boulevard Lincoln Lewes',
      'drivetrain': 'AWD',
    };
    final unitSoldOffWebsite = <String, dynamic>{
      'vin': '5LM5J7XC0TGL20202',
      'stockNumber': 'L2020',
      'title': '2026 Lincoln Nautilus Reserve',
      'year': 2026,
      'make': 'Lincoln',
      'model': 'Nautilus',
      'trim': 'Reserve',
      'condition': 'New',
      'price': 61200.0,
      'location': 'Preston Lincoln of Hurlock',
      'drivetrain': 'AWD',
    };

    final created = await LocalScoutEngine.createGuest(
      name: 'Evelyn Ward',
      make: 'Lincoln',
      model: 'Nautilus',
      mockCandidatesOverride: [unitStillInStock, unitSoldOffWebsite],
    );
    expect(created.matchesFound, 2);

    // Mark the soon-to-be-sold Reserve as a Selected Candidate
    await LocalScoutEngine.setMatchSelectedCandidate(
      guestId: created.guest.id,
      vin: '5LM5J7XC0TGL20202',
      selected: true,
    );

    // Simulate 5LM5J7XC0TGL20202 leaving prestonmotor.com while 5LM5J7XC0TGL10101 remains live
    LocalScoutEngine.setMockWebsiteVinsVerifierForTest((vins) async {
      return <String, Map<String, dynamic>>{
        '5LM5J7XC0TGL10101': unitStillInStock,
      };
    });

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 2200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: created.guest.id,
          onDataChanged: () {},
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Delisted Reserve is automatically removed from Found Matches & Marked Vehicles on open!
    expect(find.text('Found Matches (1)'), findsOneWidget);
    expect(find.text('2026 Lincoln Nautilus Premiere'), findsOneWidget);
    expect(find.text('2026 Lincoln Nautilus Reserve'), findsNothing);
    expect(find.text('1 Marked'), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'Cloud sync prunes and never resurrects vehicles removed from prestonmotor.com across devices',
      () {
    final staleDeviceSnapshot = <String, dynamic>{
      'schemaVersion': 2,
      'guests': [
        {
          'id': 'guest-sync-1',
          'name': 'Noah Bennett',
          'make': 'Ford',
          'model': 'Bronco',
          'createdAt': '2026-11-27T08:00:00Z',
          'updatedAt': '2026-11-27T08:00:00Z',
          'lastFullScanAt': '2026-11-27T08:00:00Z',
        },
        {
          'id': 'guest-sync-2',
          'name': 'Maya Patel',
          'make': 'Ford',
          'model': 'Bronco',
          'createdAt': '2026-11-27T08:05:00Z',
          'updatedAt': '2026-11-27T08:05:00Z',
          'lastFullScanAt': '2026-11-27T08:05:00Z',
        },
      ],
      'deletedGuestIds': <String, String>{},
      'delistedWebsiteVins': <String, String>{},
      'matches': [
        {
          'id': 'm-sold-1',
          'guestId': 'guest-sync-1',
          'vin': '1FMEE5DP0TLB77777',
          'title': '2026 Ford Bronco Badlands',
          'make': 'Ford',
          'model': 'Bronco',
          'price': 56900.0,
          'foundAt': '2026-11-27T08:00:00Z',
          'lastSeenAt': '2026-11-27T08:00:00Z',
        },
        {
          'id': 'm-sold-2',
          'guestId': 'guest-sync-2',
          'vin': '1FMEE5DP0TLB77777',
          'title': '2026 Ford Bronco Badlands',
          'make': 'Ford',
          'model': 'Bronco',
          'price': 56900.0,
          'foundAt': '2026-11-27T08:05:00Z',
          'lastSeenAt': '2026-11-27T08:05:00Z',
        },
        {
          'id': 'm-keep-1',
          'guestId': 'guest-sync-1',
          'vin': '1FMDE5BH0TLB88888',
          'title': '2026 Ford Bronco Big Bend',
          'make': 'Ford',
          'model': 'Bronco',
          'price': 44900.0,
          'foundAt': '2026-11-27T08:00:00Z',
          'lastSeenAt': '2026-11-27T08:00:00Z',
        },
      ],
    };

    final freshDeviceSnapshot = <String, dynamic>{
      'schemaVersion': 2,
      'guests': [
        {
          'id': 'guest-sync-1',
          'name': 'Noah Bennett',
          'make': 'Ford',
          'model': 'Bronco',
          'createdAt': '2026-11-27T08:00:00Z',
          'updatedAt': '2026-11-27T14:00:00Z',
          'lastFullScanAt': '2026-11-27T14:00:00Z',
        },
      ],
      'deletedGuestIds': <String, String>{},
      'delistedWebsiteVins': <String, String>{
        '1FMEE5DP0TLB77777': '2026-11-27T14:00:00Z',
      },
      'matches': [
        {
          'id': 'm-keep-1',
          'guestId': 'guest-sync-1',
          'vin': '1FMDE5BH0TLB88888',
          'title': '2026 Ford Bronco Big Bend',
          'make': 'Ford',
          'model': 'Bronco',
          'price': 44900.0,
          'foundAt': '2026-11-27T08:00:00Z',
          'lastSeenAt': '2026-11-27T14:00:00Z',
        },
      ],
    };

    // Merge in BOTH directions: sold VIN 1FMEE5DP0TLB77777 must be removed from BOTH guest-sync-1 and guest-sync-2!
    final mergedStaleToFresh =
        LocalScoutEngine.simulateMultiDeviceCloudMergeForTest(
      deviceASnapshot: staleDeviceSnapshot,
      deviceBSnapshot: freshDeviceSnapshot,
    );
    final matchesA = mergedStaleToFresh['matches'] as List<dynamic>;
    expect(matchesA.length, 1);
    expect((matchesA.first as Map)['vin'], '1FMDE5BH0TLB88888');

    final mergedFreshToStale =
        LocalScoutEngine.simulateMultiDeviceCloudMergeForTest(
      deviceASnapshot: freshDeviceSnapshot,
      deviceBSnapshot: staleDeviceSnapshot,
    );
    final matchesB = mergedFreshToStale['matches'] as List<dynamic>;
    expect(matchesB.length, 1);
    expect((matchesB.first as Map)['vin'], '1FMDE5BH0TLB88888');

    LocalScoutEngine.resetForTest();
  });

  testWidgets(
      'Client contact info (name, phone, email) can be updated after initial search across GuestMatchesScreen and GuestListScreen while preserving matches, selected candidates, notifications, and calendar events',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');

    String persistedJson = jsonEncode({
      'schemaVersion': 2,
      'guests': [
        {
          'id': 'guest-contact-1',
          'name': 'Alex Rivera',
          'phone': null,
          'email': null,
          'make': 'Ford',
          'model': 'Explorer',
          'trim': 'XLT',
          'createdAt': '2026-11-26T09:00:00Z',
          'updatedAt': '2026-11-26T09:00:00Z',
          'lastFullScanAt': '2026-11-26T09:00:00Z',
          'clientNotes': [
            {
              'id': 'note-alex-1',
              'text': 'Walk-in guest — waiting on cell number.',
              'createdAt': '2026-11-26T09:02:00Z',
            },
          ],
        },
      ],
      'matches': [
        {
          'id': 'match-alex-1',
          'guestId': 'guest-contact-1',
          'vin': '1FMSK8DH0RGA55555',
          'stockNumber': 'P55555',
          'title': '2025 Ford Explorer XLT 4WD',
          'year': 2025,
          'make': 'Ford',
          'model': 'Explorer',
          'trim': 'XLT',
          'price': 42990.0,
          'location': 'Preston Ford of Hurlock',
          'foundAt': '2026-11-26T09:05:00Z',
          'lastSeenAt': '2026-11-26T09:05:00Z',
          'isSelectedCandidate': true,
          'selectedAt': '2026-11-26T09:10:00Z',
        },
      ],
      'notifications': [
        {
          'id': 'notif-alex-1',
          'guestId': 'guest-contact-1',
          'guestName': 'Alex Rivera',
          'vin': '1FMSK8DH0RGA55555',
          'vehicleModel': 'Ford Explorer',
          'vehicleTitle': '2025 Ford Explorer XLT 4WD',
          'message': 'New Ford Explorer found for Alex Rivera',
          'slotLabel': '2:00 PM Daily Search',
          'createdAt': '2026-11-26T14:00:00Z',
        },
      ],
      'calendarEvents': [
        {
          'id': 'cal-alex-1',
          'guestId': 'guest-contact-1',
          'guestName': 'Alex Rivera',
          'guestPhone': '',
          'eventDate': '2026-11-26',
          'startAt': '2026-11-26T14:30:00',
          'endAt': '2026-11-26T15:00:00',
          'title': 'Call Alex Rivera — Match Found: Ford Explorer',
          'description': 'Matched vehicle ready at Preston Ford of Hurlock.',
          'location': 'Preston Ford of Hurlock',
          'vehicleSummary': 'Ford Explorer',
          'provider': 'local_schedule',
          'createdAt': '2026-11-26T14:00:00Z',
        },
      ],
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedJson;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['json'] is String) {
            persistedJson = args['json'] as String;
          }
          return true;
        }
        return true;
      },
    );

    await LocalScoutEngine.ensureInitialized();

    int dataChangedCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: 'guest-contact-1',
          onDataChanged: () => dataChangedCalls++,
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Initially shows Add Contact button when no phone or email is on file
    expect(
      find.byKey(const ValueKey('client_contact_info_summary')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('edit_client_contact_button')),
      findsOneWidget,
    );
    expect(find.text('Add Contact'), findsOneWidget);

    // Open EditClientContactDialog and add phone, email, and updated name
    await tester.tap(find.byKey(const ValueKey('edit_client_contact_button')));
    await tester.pumpAndSettle();

    expect(find.text('Edit Client Contact Info'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('dialog_contact_name_input')),
      'Alexander Rivera',
    );
    await tester.enterText(
      find.byKey(const ValueKey('dialog_contact_phone_input')),
      '(410) 555-0148',
    );
    await tester.enterText(
      find.byKey(const ValueKey('dialog_contact_email_input')),
      'alex.rivera@example.com',
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('dialog_save_contact_button')));
    await tester.pumpAndSettle();

    // Flush 700ms Google Drive auto-save debounce timer if active
    await tester.pump(const Duration(seconds: 1));

    expect(dataChangedCalls, greaterThanOrEqualTo(1));
    expect(
      find.byKey(const ValueKey('client_contact_info_summary')),
      findsOneWidget,
    );
    expect(find.text('(410) 555-0148'), findsWidgets);
    expect(find.text('alex.rivera@example.com'), findsWidgets);
    expect(
      find.textContaining('Target Vehicles for Alexander Rivera'),
      findsOneWidget,
    );

    // Verify existing match, Selected Candidate status, and client notes are untouched
    final detailAfter =
        await LocalScoutEngine.getGuestWithMatches('guest-contact-1');
    expect(detailAfter.guest.name, 'Alexander Rivera');
    expect(detailAfter.guest.phone, '(410) 555-0148');
    expect(detailAfter.guest.email, 'alex.rivera@example.com');
    expect(detailAfter.guest.clientNotes.length, 1);
    expect(detailAfter.matches.length, 1);
    expect(detailAfter.matches.first.vin, '1FMSK8DH0RGA55555');
    expect(detailAfter.matches.first.isSelectedCandidate, isTrue);

    // Verify notifications and calendar events were updated to reflect new contact details
    expect(
      MatchNotificationService.instance.notifications.first.guestName,
      'Alexander Rivera',
    );
    expect(
      MatchNotificationService.instance.notifications.first.message,
      contains('Alexander Rivera'),
    );
    expect(
      CalendarService.instance.events.first.guestName,
      'Alexander Rivera',
    );
    expect(
      CalendarService.instance.events.first.guestPhone,
      '(410) 555-0148',
    );
    expect(
      CalendarService.instance.events.first.title,
      contains('Call Alexander Rivera'),
    );
    expect(
      CalendarService.instance.events.first.description,
      contains('(410) 555-0148'),
    );

    // Verify GuestListScreen displays contact info, filters by phone/email, and supports inline editing
    final guests = await LocalScoutEngine.getAllGuests();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GuestListScreen(
            guests: guests,
            isLoading: false,
            onSelectGuest: (_) {},
            onSwitchToIntake: () {},
            onRefresh: () => dataChangedCalls++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Alexander Rivera'), findsOneWidget);
    expect(find.text('(410) 555-0148'), findsOneWidget);
    expect(find.text('alex.rivera@example.com'), findsOneWidget);

    // Filter by phone number
    await tester.enterText(find.byType(TextField).first, '555-0148');
    await tester.pumpAndSettle();
    expect(find.text('Alexander Rivera'), findsOneWidget);

    // Edit contact directly from GuestListScreen row (e.g. update phone and clear email)
    await tester.tap(
      find.byKey(const ValueKey('guest_list_edit_contact_guest-contact-1')),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('dialog_contact_phone_input')),
      '(302) 555-0188',
    );
    await tester.enterText(
      find.byKey(const ValueKey('dialog_contact_email_input')),
      '',
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('dialog_save_contact_button')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));

    final detailFinal =
        await LocalScoutEngine.getGuestWithMatches('guest-contact-1');
    expect(detailFinal.guest.phone, '(302) 555-0188');
    expect(detailFinal.guest.email, isEmpty);
    expect(detailFinal.matches.length, 1);

    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    LocalScoutEngine.resetForTest();
  });

  test(
      'Multi-device cloud sync propagates updated client contact info (including cleared fields) across devices without losing matches or notes',
      () {
    LocalScoutEngine.resetForTest();

    final olderDeviceSnapshot = <String, dynamic>{
      'schemaVersion': 2,
      'guests': [
        {
          'id': 'guest-contact-sync',
          'name': 'Morgan Ellis',
          'phone': '(410) 555-0100',
          'email': 'old.morgan@example.com',
          'make': 'Mazda',
          'model': 'CX-90',
          'createdAt': '2026-11-27T08:00:00Z',
          'updatedAt': '2026-11-27T08:00:00Z',
          'lastFullScanAt': '2026-11-27T08:00:00Z',
          'clientNotes': [
            {
              'id': 'note-1',
              'text': 'Wants Captain Chairs.',
              'createdAt': '2026-11-27T08:01:00Z',
            },
          ],
        },
      ],
      'matches': [
        {
          'id': 'm-cx90-1',
          'guestId': 'guest-contact-sync',
          'vin': 'JM3KKDHD0R1100200',
          'title': '2025 Mazda CX-90 3.3 Turbo Preferred Plus',
          'make': 'Mazda',
          'model': 'CX-90',
          'price': 45900.0,
          'foundAt': '2026-11-27T08:00:00Z',
          'lastSeenAt': '2026-11-27T08:00:00Z',
          'isSelectedCandidate': true,
        },
      ],
    };

    final updatedContactSnapshot = <String, dynamic>{
      'schemaVersion': 2,
      'guests': [
        {
          'id': 'guest-contact-sync',
          'name': 'Morgan Ellis-Wright',
          'phone': '(410) 555-0199',
          'email': null, // Cleared obsolete email on Device B
          'make': 'Mazda',
          'model': 'CX-90',
          'createdAt': '2026-11-27T08:00:00Z',
          'updatedAt': '2026-11-27T15:00:00Z',
          'lastFullScanAt': '2026-11-27T08:00:00Z',
          'clientNotes': [
            {
              'id': 'note-1',
              'text': 'Wants Captain Chairs.',
              'createdAt': '2026-11-27T08:01:00Z',
            },
          ],
        },
      ],
      'matches': [
        {
          'id': 'm-cx90-1',
          'guestId': 'guest-contact-sync',
          'vin': 'JM3KKDHD0R1100200',
          'title': '2025 Mazda CX-90 3.3 Turbo Preferred Plus',
          'make': 'Mazda',
          'model': 'CX-90',
          'price': 45900.0,
          'foundAt': '2026-11-27T08:00:00Z',
          'lastSeenAt': '2026-11-27T08:00:00Z',
          'isSelectedCandidate': true,
        },
      ],
    };

    final merged = LocalScoutEngine.simulateMultiDeviceCloudMergeForTest(
      deviceASnapshot: olderDeviceSnapshot,
      deviceBSnapshot: updatedContactSnapshot,
    );
    final mergedGuests = merged['guests'] as List<dynamic>;
    final guestMap = mergedGuests.first as Map<String, dynamic>;
    expect(guestMap['name'], 'Morgan Ellis-Wright');
    expect(guestMap['phone'], '(410) 555-0199');
    expect(guestMap['email'], isNull);

    final mergedMatches = merged['matches'] as List<dynamic>;
    expect(mergedMatches.length, 1);
    expect((mergedMatches.first as Map)['isSelectedCandidate'], isTrue);

    LocalScoutEngine.resetForTest();
  });

  test(
      'WindowStickerService validates 17-character VINs, extracts embedded VINs, and defaults to Auto iPacket StickerPull credentials',
      () {
    expect(
      WindowStickerService.stickerPullPortalUrl,
      'https://dpapp.autoipacket.com/stickerpull',
    );
    expect(
      WindowStickerService.defaultUsername,
      'oonyeador@prestonmotor.com',
    );
    expect(WindowStickerService.defaultPassword, 'Destiny703!1*');

    final valid = WindowStickerService.validateAndExtractVin(
      '1ftfw3l87rkf38272',
    );
    expect(valid.valid, isTrue);
    expect(valid.vin, '1FTFW3L87RKF38272');

    final embedded = WindowStickerService.validateAndExtractVin(
      'https://dpapp.autoipacket.com/stickerpull/3TMCZ5AN9NM453399?source=dealer',
    );
    expect(embedded.valid, isTrue);
    expect(embedded.vin, '3TMCZ5AN9NM453399');

    final invalidIoq = WindowStickerService.validateAndExtractVin(
      '1FTFW3L87RKF3827I',
    );
    expect(invalidIoq.valid, isFalse);
    expect(invalidIoq.error, contains('I, O, or Q'));

    final shortVin = WindowStickerService.validateAndExtractVin('1FTFW3L87');
    expect(shortVin.valid, isFalse);
    expect(shortVin.error, contains('17 characters'));
  });

  testWidgets(
      'MainShellScreen exposes Page 4 (Window Sticker) and WindowStickerScreen pulls OEM window sticker via Auto iPacket StickerPull and Gemini',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    const calChannel = MethodChannel('com.prestonmotor.scout/calendar');

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') {
          return jsonEncode({
            'schemaVersion': 2,
            'guests': [],
            'matches': [],
            'settings': {'calendarPromptDismissed': true},
          });
        }
        return true;
      },
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      calChannel,
      (call) async {
        if (call.method == 'hasCalendarPermission') return true;
        return null;
      },
    );

    WindowStickerService.mockRecentHandler = () async => const [
          RecentWindowStickerEntry(
            vin: '3TMCZ5AN9NM453399',
            year: 2022,
            make: 'TOYOTA',
            model: 'Tacoma',
            vehicleTitle: '2022 TOYOTA Tacoma',
            pulledAt: '2026-11-27T18:00:00Z',
          ),
        ];

    String? pulledVin;
    WindowStickerService.mockPullHandler = (String vin) async {
      pulledVin = vin;
      return WindowStickerResult(
        vin: vin,
        portalUrl: 'https://dpapp.autoipacket.com/stickerpull',
        accountEmail: 'oonyeador@prestonmotor.com',
        pulledAt: '2026-11-27T21:00:00Z',
        year: 2024,
        make: 'FORD',
        model: 'F-150',
        trim: 'XLT',
        vehicleTitle: '2024 FORD F-150 XLT',
        bodyStyle: 'Pickup',
        exteriorColor: 'Oxford White',
        interiorColor: 'Medium Dark Slate',
        engine: '3.5L V6 EcoBoost',
        transmission: '10-Speed Automatic',
        drivetrain: '4WD',
        cityMpg: 18,
        highwayMpg: 23,
        combinedMpg: 20,
        baseMsrp: 52410,
        optionsTotal: 6250,
        destinationCharge: 1995,
        totalMsrp: 60655,
        packagesAndOptions: const [
          WindowStickerOptionItem(
            code: '302A',
            description: 'Equipment Group 302A High',
            price: 5955,
          ),
          WindowStickerOptionItem(
            code: 'FX4',
            description: 'FX4 Off-Road Package',
            price: 295,
          ),
        ],
        standardHighlights: const [
          'SYNC 4 with 12-inch Touchscreen',
          'Ford Co-Pilot360 2.0',
          'Class IV Trailer Hitch',
        ],
        warrantySummary: '3yr/36,000 mi Bumper-to-Bumper • 5yr/60,000 mi Powertrain',
        salesSummary:
            'Well-equipped 2024 Ford F-150 XLT 4WD with Equipment Group 302A High and FX4 Off-Road Package.',
        pdfUrl:
            'https://djapi.autoipacket.com/v2/sticker-puller/download/1FTFW3L87RKF38272?token=mock',
        fileName: 'WindowSticker-1FTFW3L87RKF38272.pdf',
        pdfSizeBytes: 2130722,
        geminiAnalyzed: true,
        geminiToolInvoked: true,
      );
    };

    await tester.pumpWidget(
      MaterialApp(
        home: MainShellScreen(
          themeMode: ThemeMode.light,
          onToggleTheme: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify Page 4 ("Window Sticker") is present in navigation and switches cleanly
    expect(find.text('Window Sticker'), findsOneWidget);
    await tester.tap(find.text('Window Sticker'));
    await tester.pumpAndSettle();

    expect(find.byType(WindowStickerScreen), findsOneWidget);
    expect(
      find.text('Vehicle OEM Window Sticker Lookup'),
      findsOneWidget,
    );
    expect(
      find.text('oonyeador@prestonmotor.com'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('recent_sticker_chip_3TMCZ5AN9NM453399')),
      findsOneWidget,
    );

    // Invalid short VIN shows validation message
    await tester.enterText(
      find.byKey(const ValueKey('window_sticker_vin_input')),
      '1FTFW3L',
    );
    await tester.tap(
      find.byKey(const ValueKey('pull_window_sticker_button')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('window_sticker_error_banner')),
      findsOneWidget,
    );

    // Valid 17-character VIN pulls the OEM Window Sticker & displays full Gemini breakdown
    await tester.enterText(
      find.byKey(const ValueKey('window_sticker_vin_input')),
      '1FTFW3L87RKF38272',
    );
    await tester.tap(
      find.byKey(const ValueKey('pull_window_sticker_button')),
    );
    await tester.pumpAndSettle();

    expect(pulledVin, '1FTFW3L87RKF38272');
    expect(
      find.byKey(const ValueKey('window_sticker_result_card')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('window_sticker_inline_preview_card')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('window_sticker_specs_card')),
      findsOneWidget,
    );
    expect(find.text('2024 FORD F-150 XLT'), findsOneWidget);
    expect(find.text('Total MSRP: \$60,655'), findsOneWidget);
    expect(find.text('Equipment Group 302A High'), findsOneWidget);
    expect(find.text('FX4 Off-Road Package'), findsOneWidget);
    expect(find.text('Oxford White'), findsOneWidget);
    expect(find.text('18 City / 23 Hwy / 20 Comb'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('download_window_sticker_pdf_button')),
      findsOneWidget,
    );

    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(calChannel, null);
    LocalScoutEngine.resetForTest();
  });

  test(
      'ApiService standalone engine flag and vehicle photo URL resolution handle empty and prestonmotor URLs cleanly',
      () async {
    await ApiService.ensureWebBackendChecked();
    expect(ApiService.isUsingLocalEngine, isTrue);
    expect(ApiService.resolveVehiclePhotoUrl(''), '');
    expect(
      ApiService.resolveVehiclePhotoUrl(
        'https://www.prestonmotor.com/inventoryphotos/1234/1FTFW3L87RKF38272/ip/1.jpg',
      ),
      isNotEmpty,
    );
  });

  testWidgets(
      'Global Web OAuth Client ID parses raw IDs and Google Cloud JSON so end users never have to input OAuth settings',
      (WidgetTester tester) async {
    // 0. Built-in Web OAuth Client ID is active out of the box for all users
    expect(
      OAuthDefaults.builtInWebClientId,
      '950017495663-me7m8thd9sf9mssvcaga1ceqbacf7r0o.apps.googleusercontent.com',
    );

    // 1. Plain Client ID string
    final plain = OAuthDefaults.extractGoogleOAuthCredentials(
      '  9876543210-prestonweb123.apps.googleusercontent.com  ',
    );
    expect(
      plain.clientId,
      '9876543210-prestonweb123.apps.googleusercontent.com',
    );

    // 2. Google Cloud Console downloaded Web OAuth JSON
    const googleWebJson = '''
    {
      "web": {
        "client_id": "1122334455-abcxyz999.apps.googleusercontent.com",
        "project_id": "preston-guest-scout",
        "auth_uri": "https://accounts.google.com/o/oauth2/auth",
        "token_uri": "https://oauth2.googleapis.com/token",
        "javascript_origins": ["https://sending2obi-888.github.io"]
      }
    }
    ''';
    final fromWebJson =
        OAuthDefaults.extractGoogleOAuthCredentials(googleWebJson);
    expect(
      fromWebJson.clientId,
      '1122334455-abcxyz999.apps.googleusercontent.com',
    );

    // 3. Global pre-configured Web OAuth Client ID makes effectiveOAuthClientId active for all users with zero user input
    final sync = GoogleDriveSyncService.instance;
    sync.setGlobalWebOAuthClientIdForTest(OAuthDefaults.builtInWebClientId);
    expect(sync.hasGlobalWebOAuthClientId, isTrue);
    expect(
      sync.effectiveOAuthClientId,
      '950017495663-me7m8thd9sf9mssvcaga1ceqbacf7r0o.apps.googleusercontent.com',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GoogleAccountSyncDialog(onSynced: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('global_web_oauth_ready_badge')),
      findsOneWidget,
    );
    expect(
      find.text('Pre-configured for all users — no OAuth setup required'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Advanced OAuth Override (Optional — Pre-Configured for All Users)',
      ),
      findsOneWidget,
    );

    sync.setGlobalWebOAuthClientIdForTest(OAuthDefaults.builtInWebClientId);
  });

  testWidgets(
      'GuestMatchesScreen renders third-party dealership search field under Marked Vehicles, opens overlay without adding unselected matches to Found Matches, supports Cancel Extra Search rollback, and keeps only Selected Candidates',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    const calChannel = MethodChannel('com.prestonmotor.scout/calendar');

    String persistedStore =
        '{"guests":[],"matches":[],"notifications":[],"calendarEvents":[]}';

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      calChannel,
      (call) async => false,
    );

    final prestonInventory = <Map<String, dynamic>>[
      {
        'vin': '1FTFW1E50SFA00001',
        'stockNumber': 'P1001',
        'title': '2025 Ford F-150 XLT SuperCrew 4WD',
        'year': 2025,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 52490.0,
        'location': 'Preston Ford of Hurlock',
        'mileage': 8,
        'drivetrain': '4WD',
        'doors': '4-Door',
        'bedLength': '5.5',
        'highlights': ['4WD', '360 Camera'],
      },
    ];

    LocalScoutEngine.setMockWebsiteVinsVerifierForTest(
      (vins) async => <String, Map<String, dynamic>>{
        '1FTFW1E50SFA00001': prestonInventory.first,
      },
    );

    final created = await LocalScoutEngine.createGuest(
      name: 'Taylor Morgan',
      phone: '(410) 555-0188',
      make: 'Ford',
      model: 'F-150',
      trim: 'XLT',
      maxPrice: 58000,
      mockCandidatesOverride: prestonInventory,
    );
    expect(created.matchesFound, 1);

    // Mock external dealership inventory (2 matching F-150 XLTs + 1 non-matching Explorer)
    String? searchedUrl;
    ThirdPartyDealerService.mockInventoryFetcher = (url, guest) async {
      searchedUrl = url;
      return (
        dealershipName: 'Koons Ford of Annapolis',
        vehicles: <Map<String, dynamic>>[
          {
            'vin': '1FTFW1E50SFA11111',
            'stockNumber': 'KF111',
            'title': '2025 Ford F-150 XLT 4WD',
            'year': 2025,
            'make': 'Ford',
            'model': 'F-150',
            'trim': 'XLT',
            'condition': 'New',
            'price': 50995.0,
            'location': 'Koons Ford of Annapolis',
            'mileage': 11,
            'drivetrain': '4WD',
            'doors': '4-Door',
            'bedLength': '5.5',
            'listingUrl': 'https://www.koonsford.com/new/1FTFW1E50SFA11111',
            'highlights': ['4WD', 'Heated Seats'],
          },
          {
            'vin': '1FTFW1E50SFA22222',
            'stockNumber': 'KF222',
            'title': '2025 Ford F-150 XLT FX4 4WD',
            'year': 2025,
            'make': 'Ford',
            'model': 'F-150',
            'trim': 'XLT',
            'condition': 'New',
            'price': 54990.0,
            'location': 'Koons Ford of Annapolis',
            'mileage': 14,
            'drivetrain': '4WD',
            'doors': '4-Door',
            'bedLength': '5.5',
            'listingUrl': 'https://www.koonsford.com/new/1FTFW1E50SFA22222',
            'highlights': ['FX4 Off-Road'],
          },
          {
            'vin': '1FMSK8DH0SGA99999',
            'stockNumber': 'KF999',
            'title': '2025 Ford Explorer XLT',
            'year': 2025,
            'make': 'Ford',
            'model': 'Explorer',
            'trim': 'XLT',
            'condition': 'New',
            'price': 43990.0,
            'location': 'Koons Ford of Annapolis',
            'mileage': 6,
            'drivetrain': 'AWD',
          },
        ],
      );
    };

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1100, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: created.guest.id,
          onDataChanged: () {},
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Verify field is positioned directly UNDER Marked Vehicles and ABOVE Found Matches
    final markedToggleFinder =
        find.byKey(const ValueKey('marked_vehicles_dropdown_toggle'));
    final thirdPartyCardFinder =
        find.byKey(const ValueKey('third_party_dealership_search_card'));
    final foundHeaderFinder = find.text('Found Matches (1)');
    expect(markedToggleFinder, findsOneWidget);
    expect(thirdPartyCardFinder, findsOneWidget);
    expect(foundHeaderFinder, findsOneWidget);

    final markedDy = tester.getTopLeft(markedToggleFinder).dy;
    final thirdPartyDy = tester.getTopLeft(thirdPartyCardFinder).dy;
    final foundDy = tester.getTopLeft(foundHeaderFinder).dy;
    expect(thirdPartyDy, greaterThan(markedDy));
    expect(foundDy, greaterThan(thirdPartyDy));

    // 2. Enter third-party website & search -> Overlay opens; Found Matches stays at (1)!
    await tester.enterText(
      find.byKey(const ValueKey('third_party_website_input')),
      'www.koonsford.com',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('search_third_party_website_button')),
    );
    await tester.pumpAndSettle();

    expect(searchedUrl, 'https://www.koonsford.com');
    expect(
      find.byKey(const ValueKey('third_party_matches_overlay')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overlay_match_card_1FTFW1E50SFA11111')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overlay_match_card_1FTFW1E50SFA22222')),
      findsOneWidget,
    );
    // Non-matching Explorer is NOT shown
    expect(
      find.byKey(const ValueKey('overlay_match_card_1FMSK8DH0SGA99999')),
      findsNothing,
    );
    // Stored Found Matches still has ONLY the 1 Preston vehicle prior to candidate selection!
    final beforeSelectStored =
        await LocalScoutEngine.getGuestWithMatches(created.guest.id);
    expect(beforeSelectStored.matches.length, 1);

    // 3. Select a candidate inside overlay, then tap "Cancel Extra Search" -> rolls back & cancels entirely!
    await tester.tap(
      find.byKey(const ValueKey('overlay_select_candidate_1FTFW1E50SFA11111')),
    );
    await tester.pumpAndSettle();
    expect(
      (await LocalScoutEngine.getGuestWithMatches(created.guest.id))
          .matches
          .length,
      2,
    );

    await tester.tap(
      find.byKey(const ValueKey('cancel_third_party_search_button')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('third_party_matches_overlay')),
      findsNothing,
    );
    expect(find.text('Found Matches (1)'), findsOneWidget);
    expect(find.text('0 Marked'), findsOneWidget);

    // 4. Search again -> select 1 candidate (`1FTFW1E50SFA11111`) -> tap Done -> ONLY selected candidate is added!
    await tester.enterText(
      find.byKey(const ValueKey('third_party_website_input')),
      'koonsford.com',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('search_third_party_website_button')),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('overlay_select_candidate_1FTFW1E50SFA11111')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('done_third_party_search_button')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Found Matches (2)'), findsOneWidget);
    expect(find.text('1 Marked'), findsOneWidget);
    expect(find.text('External • koonsford.com'), findsOneWidget);

    final afterDoneStored =
        await LocalScoutEngine.getGuestWithMatches(created.guest.id);
    expect(afterDoneStored.matches.length, 2);
    expect(
      afterDoneStored.matches.any((m) => m.vin == '1FTFW1E50SFA11111'),
      isTrue,
    );
    // Unselected second third-party match (`1FTFW1E50SFA22222`) was NEVER added to Found Matches!
    expect(
      afterDoneStored.matches.any((m) => m.vin == '1FTFW1E50SFA22222'),
      isFalse,
    );

    // 5. Re-scanning prestonmotor.com & verifying website inventory preserves the selected third-party candidate!
    await LocalScoutEngine.verifyStoredMatchesOnWebsite(
      guestId: created.guest.id,
      force: true,
    );
    await LocalScoutEngine.runSearchForSingleGuest(
      created.guest.id,
      mockCandidatesOverride: prestonInventory,
    );
    final afterRescan =
        await LocalScoutEngine.getGuestWithMatches(created.guest.id);
    expect(afterRescan.matches.length, 2);
    expect(
      afterRescan.matches.any(
        (m) => m.vin == '1FTFW1E50SFA11111' && m.isSelectedCandidate,
      ),
      isTrue,
    );

    // 6. Unmarking the third-party candidate removes it from BOTH Marked Vehicles AND Found Matches!
    await LocalScoutEngine.setMatchSelectedCandidate(
      guestId: created.guest.id,
      vin: '1FTFW1E50SFA11111',
      selected: false,
    );
    final afterUnmark =
        await LocalScoutEngine.getGuestWithMatches(created.guest.id);
    expect(afterUnmark.matches.length, 1);
    expect(afterUnmark.matches.single.vin, '1FTFW1E50SFA00001');

    // Drain auto-save timer
    await tester.pump(const Duration(seconds: 1));

    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(calChannel, null);
    LocalScoutEngine.resetForTest();
  });

  test(
      'Lincoln granular trim parser & matcher supports Premier/Premiere 1-3 (I-III), Reserve 1-3 (I-III), Black Label, Equipment Groups, and VDP HTML',
      () {
    // 1. Arabic & Roman numeral normalization + Premier/Premiere spelling
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Premier 1',
      })['trim'],
      'Premiere I',
    );
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': '2026 Lincoln Nautilus Premier 2 AWD',
      })['trim'],
      'Premiere II',
    );
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': 'Lincoln Aviator Premiere III',
      })['trim'],
      'Premiere III',
    );
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'make': 'Lincoln',
        'trim': 'Premier',
      })['trim'],
      'Premiere',
    );
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': 'Lincoln Navigator Reserve 1',
      })['trim'],
      'Reserve I',
    );
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': 'Lincoln Nautilus Reserve II',
      })['trim'],
      'Reserve II',
    );
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'make': 'Lincoln',
        'model': 'Aviator',
        'trim': 'Reserve 3',
      })['trim'],
      'Reserve III',
    );
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': '2026 Lincoln Nautilus Black Label',
      })['trim'],
      'Black Label',
    );
    // Non-Lincoln "Premier" (Chevrolet) remains "Premier"
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'make': 'Chevrolet',
        'model': 'Tahoe',
        'trim': 'Premier',
      })['trim'],
      'Premier',
    );

    // 2. Equipment Group & VDP #Options HTML extraction
    final vdpLabels =
        NaturalLanguageVehicleParser.extractLincolnVdpPackageLabelsFromHtml('''
      <div id="Options">
        <p><strong>Premiere II</strong></p>
        <ul><li>Panoramic Vista Roof</li></ul>
      </div>
      <button aria-label="2026 Lincoln Nautilus Reserve 2">Photo 2</button>
    ''');
    expect(vdpLabels, ['Premiere II']);

    final nautilus102A =
        NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle({
      'vin': '5LMPJ8J41TJ032359',
      'year': 2026,
      'make': 'Lincoln',
      'model': 'Nautilus',
      'trim': 'Premiere',
      'title': '2026 Lincoln Nautilus Premiere',
      'commentsSummary': 'Equipment Group 102A, Panoramic Roof',
    });
    expect(nautilus102A['trim'], 'Premiere II');
    expect(nautilus102A['title'], '2026 Lincoln Nautilus Premiere II');

    final aviator202A =
        NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle({
      'vin': '5LM5J7XC0TGL11111',
      'year': 2026,
      'make': 'Lincoln',
      'model': 'Aviator',
      'trim': 'Reserve',
      'title': '2026 Lincoln Aviator Reserve',
      'commentsSummary': 'Equipment Group 202A, Illumination Package',
    });
    expect(aviator202A['trim'], 'Reserve III');
    expect(aviator202A['title'], '2026 Lincoln Aviator Reserve III');

    // 3. Family vs Granular matching rules across all 8 Lincoln trim configurations
    final sampleLincolns = <Map<String, dynamic>>[
      {
        'vin': '5LMPJ8J40TJ000101',
        'year': 2026,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Premiere I',
        'title': '2026 Lincoln Nautilus Premiere I',
      },
      nautilus102A,
      {
        'vin': '5LMPJ8J40TJ000103',
        'year': 2026,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Premiere',
        'title': '2026 Lincoln Nautilus Premiere',
        'fullCommentsSearchText': 'Premiere III Package (103A)',
      },
      {
        'vin': '5LMPJ8K40TJ000201',
        'year': 2026,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Reserve 1',
        'title': '2026 Lincoln Nautilus Reserve 1',
      },
      {
        'vin': '5LMPJ8K40TJ000202',
        'year': 2026,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Reserve II',
        'title': '2026 Lincoln Nautilus Reserve II',
      },
      {
        'vin': '5LMPJ8K40TJ000203',
        'year': 2026,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Reserve III',
        'title': '2026 Lincoln Nautilus Reserve III',
      },
      {
        'vin': '5LMPJ8L40TJ000800',
        'year': 2026,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Black Label',
        'title': '2026 Lincoln Nautilus Black Label',
      },
    ];

    List<String> matchingVinsForTrim(String requestedTrim) {
      return sampleLincolns
          .where((v) =>
              NaturalLanguageVehicleParser.doesVehicleMatchTrim(requestedTrim, v))
          .map((v) => v['vin'] as String)
          .toList();
    }

    // Broad family "Premier" / "Premiere" matches all 3 Premiere levels
    expect(matchingVinsForTrim('Premier'), [
      '5LMPJ8J40TJ000101',
      '5LMPJ8J41TJ032359',
      '5LMPJ8J40TJ000103',
    ]);
    // Granular Premiere levels match ONLY their exact sub-level
    expect(matchingVinsForTrim('Premier 1'), ['5LMPJ8J40TJ000101']);
    expect(matchingVinsForTrim('Premiere I'), ['5LMPJ8J40TJ000101']);
    expect(matchingVinsForTrim('Premier 2'), ['5LMPJ8J41TJ032359']);
    expect(matchingVinsForTrim('Premiere II'), ['5LMPJ8J41TJ032359']);
    expect(matchingVinsForTrim('Premier 3'), ['5LMPJ8J40TJ000103']);
    expect(matchingVinsForTrim('Premiere III'), ['5LMPJ8J40TJ000103']);

    // Broad family "Reserve" matches all 3 Reserve levels
    expect(matchingVinsForTrim('Reserve'), [
      '5LMPJ8K40TJ000201',
      '5LMPJ8K40TJ000202',
      '5LMPJ8K40TJ000203',
    ]);
    // Granular Reserve levels match ONLY their exact sub-level
    expect(matchingVinsForTrim('Reserve 1'), ['5LMPJ8K40TJ000201']);
    expect(matchingVinsForTrim('Reserve I'), ['5LMPJ8K40TJ000201']);
    expect(matchingVinsForTrim('Reserve 2'), ['5LMPJ8K40TJ000202']);
    expect(matchingVinsForTrim('Reserve II'), ['5LMPJ8K40TJ000202']);
    expect(matchingVinsForTrim('Reserve 3'), ['5LMPJ8K40TJ000203']);
    expect(matchingVinsForTrim('Reserve III'), ['5LMPJ8K40TJ000203']);

    // Black Label matches ONLY Black Label
    expect(matchingVinsForTrim('Black Label'), ['5LMPJ8L40TJ000800']);
  });

  testWidgets(
      'Lincoln Trim Level selector chips & granular trim badges work end-to-end across HomeIntakeScreen, GuestMatchesScreen, AddVehicleCriteriaDialog, and MatchDetailScreen',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1100);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // 1. HomeIntakeScreen shows Lincoln Trim Level selector chips when Lincoln is entered
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeIntakeScreen(
            status: const SystemStatus(geminiConfigured: true),
            onGuestCreated: () {},
            onOpenGuestMatches: (_) {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('lincoln_trim_selector_bar')),
      findsNothing,
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Make'),
      'Lincoln',
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('lincoln_trim_selector_bar')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('lincoln_trim_chip_premiere_i')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('lincoln_trim_chip_reserve_ii')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('lincoln_trim_chip_black_label')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('lincoln_trim_chip_reserve_ii')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Trim: Reserve II'), findsOneWidget);

    // 2. Create Lincoln search with "Reserve 2" against mixed granular Lincoln inventory
    final lincolnInventory = <Map<String, dynamic>>[
      NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle({
        'vin': '5LMPJ8K40TJ031668',
        'stockNumber': 'L2601',
        'title': '2026 Lincoln Nautilus Reserve',
        'year': 2026,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Reserve',
        'condition': 'New',
        'price': 61990.0,
        'location': 'Boulevard Ford Lincoln of Lewes',
        'drivetrain': 'AWD',
        'exteriorColor': 'Diamond Red',
        'commentsSummary': 'Equipment Group 202A, Reserve II',
        'fullCommentsSearchText': 'Equipment Group 202A Reserve II',
      }),
      NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle({
        'vin': '5LMPJ8K40TJ031111',
        'stockNumber': 'L2602',
        'title': '2026 Lincoln Nautilus Reserve I',
        'year': 2026,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Reserve I',
        'condition': 'New',
        'price': 56990.0,
        'location': 'Boulevard Ford Lincoln of Georgetown',
        'drivetrain': 'AWD',
      }),
      NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle({
        'vin': '5LMPJ8J45TJ038648',
        'stockNumber': 'L2603',
        'title': '2026 Lincoln Nautilus Premiere',
        'year': 2026,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Premiere',
        'condition': 'New',
        'price': 59400.0,
        'location': 'Boulevard Ford Lincoln of Lewes',
        'drivetrain': 'AWD',
        'commentsSummary': 'Equipment Group 103A',
        'fullCommentsSearchText': 'Equipment Group 103A',
      }),
    ];

    final created = await LocalScoutEngine.createGuest(
      name: 'Evelyn Vance',
      make: 'Lincoln',
      model: 'Nautilus',
      trim: 'Reserve 2',
      mockCandidatesOverride: lincolnInventory,
    );
    expect(created.guest.trim, 'Reserve II');
    expect(created.matchesFound, 1);

    VehicleMatch? tappedMatch;
    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: created.guest.id,
          onDataChanged: () {},
          onSelectMatch: (m, _) => tappedMatch = m,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Displays upgraded granular title and trim badges on GuestMatchesScreen
    expect(find.text('2026 Lincoln Nautilus Reserve II'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('match_trim_badge_5LMPJ8K40TJ031668')),
      findsOneWidget,
    );
    expect(find.text('Trim: Reserve II'), findsOneWidget);

    // 3. Edit search via AddVehicleCriteriaDialog to switch to Premiere III (3)
    final targetId = created.guest.effectiveTargets.first.id;
    await tester.tap(find.byKey(ValueKey('edit_vehicle_target_$targetId')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('dialog_lincoln_trim_selector_bar')),
      findsOneWidget,
    );
    final premiereChip =
        find.byKey(const ValueKey('dialog_lincoln_trim_chip_premiere_iii'));
    await tester.ensureVisible(premiereChip);
    await tester.pumpAndSettle();
    await tester.tap(premiereChip);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    final updated = await LocalScoutEngine.updateVehicleTargetOnGuest(
      guestId: created.guest.id,
      targetId: targetId,
      condition: 'Any',
      make: 'Lincoln',
      model: 'Nautilus',
      trim: 'Premier 3',
      mockCandidatesOverride: lincolnInventory,
    );
    expect(updated.guest.trim, 'Premiere III');
    expect(updated.matches.length, 1);
    expect(updated.matches.single.vin, '5LMPJ8J45TJ038648');
    expect(
      updated.matches.single.title,
      '2026 Lincoln Nautilus Premiere III',
    );
    expect(updated.matches.single.trim, 'Premiere III');

    // 4. MatchDetailScreen displays detail_trim_badge with granular Lincoln trim
    await tester.pumpWidget(
      MaterialApp(
        home: MatchDetailScreen(
          match: updated.matches.single,
          guest: updated.guest,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('detail_trim_badge')),
      findsOneWidget,
    );
    expect(find.text('Trim: Premiere III'), findsOneWidget);
    expect(tappedMatch, isNull);

    await tester.pump(const Duration(seconds: 1));
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'scanDealerInventoryRecallFree filters another dealer inventory by Make, Model & Trim Level and returns ONLY vehicles without an active recall',
      () async {
    LocalScoutEngine.resetForTest();

    final mockKoonsInventory = <Map<String, dynamic>>[
      // 1. Matching Ford F-150 XLT with 0 recalls -> INCLUDED
      {
        'vin': '1FTFW3L87SFA10001',
        'stockNumber': 'KF101',
        'title': '2025 Ford F-150 XLT',
        'year': 2025,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 51990.0,
        'location': 'Koons Ford of Annapolis',
        'drivetrain': '4WD',
        'exteriorColor': 'Oxford White',
      },
      // 2. Matching Ford F-150 XLT whose prior recall was repaired (0 open recalls on VIN) -> INCLUDED
      {
        'vin': '1FTFW3L89SFA10002',
        'stockNumber': 'KF102',
        'title': '2025 Ford F-150 XLT',
        'year': 2025,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 49850.0,
        'location': 'Koons Ford of Annapolis',
        'drivetrain': '4WD',
        'exteriorColor': 'Carbonized Gray',
      },
      // 3. Matching Ford F-150 XLT WITH an active open recall -> EXCLUDED
      {
        'vin': '1FTFW3L80SFA10003',
        'stockNumber': 'KF103',
        'title': '2025 Ford F-150 XLT',
        'year': 2025,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 48500.0,
        'location': 'Koons Ford of Annapolis',
        'drivetrain': '4WD',
        'exteriorColor': 'Agate Black',
      },
      // 4. Different trim (Lariat) at same dealer -> IGNORED
      {
        'vin': '1FTFW5L82SFA10004',
        'stockNumber': 'KF104',
        'title': '2025 Ford F-150 Lariat',
        'year': 2025,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'Lariat',
        'condition': 'New',
        'price': 61200.0,
        'location': 'Koons Ford of Annapolis',
      },
      // 5. Different model (Explorer XLT) at same dealer -> IGNORED
      {
        'vin': '1FMSK8DH4SGA10005',
        'stockNumber': 'KF105',
        'title': '2025 Ford Explorer XLT',
        'year': 2025,
        'make': 'Ford',
        'model': 'Explorer',
        'trim': 'XLT',
        'condition': 'New',
        'price': 43900.0,
        'location': 'Koons Ford of Annapolis',
      },
    ];

    ThirdPartyDealerService.mockInventoryFetcher = (url, guest) async {
      return (
        dealershipName: 'Koons Ford of Annapolis',
        vehicles: mockKoonsInventory,
      );
    };

    final scan = await LocalScoutEngine.scanDealerInventoryRecallFree(
      websiteUrl: 'koonsford.com',
      make: 'Ford',
      model: 'F-150',
      trim: 'XLT',
      mockModelRecallsByYearMakeModel: {
        '2025|FORD|F-150': const [
          NhtsaRecallCampaign(
            campaignNumber: '25V011000',
            oemRecallNumber: '25S01',
            component: 'INSTRUMENT PANEL CLUSTER',
            summary: 'IPC display may blank out.',
            remedy: 'Dealers will update IPC software.',
          ),
        ],
      },
      mockPerVinInspector: (vin) async {
        final decoded = DecodedVinVehicle(
          vin: vin,
          year: 2025,
          make: 'Ford',
          model: 'F-150',
          trim: 'XLT',
        );
        if (vin == '1FTFW3L80SFA10003') {
          return (
            vehicle: decoded,
            openCheck: const VinOpenRecallLookup(
              verified: true,
              openRecallCount: 1,
              openRecalls: [
                VinOpenRecallRecord(
                  nhtsaPrefix: '25V011',
                  oemRecallNumber: '25S01',
                  description: 'IPC DISPLAY BLANKING',
                  statusText: 'Incomplete',
                ),
              ],
            ),
          );
        }
        return (
          vehicle: decoded,
          openCheck: const VinOpenRecallLookup(
            verified: true,
            openRecallCount: 0,
            openRecalls: [],
          ),
        );
      },
    );

    expect(scan.dealershipName, 'Koons Ford of Annapolis');
    expect(scan.totalDealerInventoryScanned, 5);
    expect(scan.matchingVehiclesFound, 3);
    expect(scan.recallFreeCount, 2);
    expect(scan.excludedRecallCount, 1);
    // Sorted by price ascending ($49,850 first, $51,990 second)
    expect(
      scan.recallFreeVehicles.map((v) => v.vin).toList(),
      ['1FTFW3L89SFA10002', '1FTFW3L87SFA10001'],
    );
    expect(scan.excludedVehicles.single.vin, '1FTFW3L80SFA10003');

    LocalScoutEngine.resetForTest();
  });

  testWidgets(
      'VinRecallScreen renders dropdown with Make, Model, Trim Level & Dealership Website URL and displays recall-free vehicles from that dealer',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'recallChecks': [],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    NhtsaRecallService.mockNautilusHybridScanHandler =
        ({bool forceRefresh = false}) async {
      return const NautilusHybridRecallScanResult(
        checkedAt: '2026-12-02T17:00:00Z',
        total2026NautilusInStock: 0,
        totalHybridsInStock: 0,
        recallFreeCount: 0,
      );
    };

    NhtsaRecallService.mockDealerInventoryRecallScanHandler = ({
      required String websiteUrl,
      required String make,
      required String model,
      required String trim,
    }) async {
      return DealerInventoryRecallScanResult(
        checkedAt: '2026-12-02T17:15:00Z',
        dealershipName: 'Sheehy Lincoln of Gaithersburg',
        websiteUrl: 'https://$websiteUrl',
        requestedMake: make,
        requestedModel: model,
        requestedTrim: 'Reserve II',
        totalDealerInventoryScanned: 42,
        matchingVehiclesFound: 3,
        recallFreeCount: 2,
        excludedRecallCount: 1,
        summary:
            'Checked 3 matching "Lincoln Nautilus Reserve II" vehicle(s) at Sheehy Lincoln of Gaithersburg against https://www.nhtsa.gov/recalls: 2 recall-free vehicle(s) ready, 1 excluded due to active recall(s).',
        recallFreeVehicles: const [
          DealerRecallFreeVehicle(
            vin: '5LMPJ8K40TJ088101',
            stockNumber: 'SL8101',
            title: '2026 Lincoln Nautilus Reserve II',
            year: 2026,
            make: 'Lincoln',
            model: 'Nautilus',
            trim: 'Reserve II',
            condition: 'New',
            price: 60450,
            location: 'Sheehy Lincoln of Gaithersburg',
            drivetrain: 'AWD',
            exteriorColor: 'Pristine White',
            listingUrl: 'https://www.sheehylincoln.com/new-88101',
            verificationNote:
                'Verified 0 active/open NHTSA recalls on VIN 5LMPJ8K40TJ088101 via www.nhtsa.gov/recalls.',
          ),
          DealerRecallFreeVehicle(
            vin: '5LMPJ8K42TJ088102',
            stockNumber: 'SL8102',
            title: '2026 Lincoln Nautilus Reserve II',
            year: 2026,
            make: 'Lincoln',
            model: 'Nautilus',
            trim: 'Reserve II',
            condition: 'New',
            price: 62190,
            location: 'Sheehy Lincoln of Gaithersburg',
            drivetrain: 'AWD',
            exteriorColor: 'Infinite Black',
            listingUrl: 'https://www.sheehylincoln.com/new-88102',
            verificationNote:
                'Verified 0 active/open NHTSA recalls on VIN 5LMPJ8K42TJ088102 via www.nhtsa.gov/recalls.',
          ),
        ],
        excludedVehicles: const [
          ExcludedNautilusHybridSummary(
            vin: '5LMPJ9K44TJ088999',
            stockNumber: 'SL8999',
            title: '2026 Lincoln Nautilus Reserve II Hybrid',
            trim: 'Reserve II',
            incompleteCount: 1,
            activeCampaigns: ['26V688000 (OEM 26S75)'],
          ),
        ],
      );
    };

    NhtsaRecallService.mockCheckHandler = (vin) async {
      return VinRecallCheckResult(
        id: 'inspect-$vin',
        vin: vin,
        nhtsaUrl: 'https://www.nhtsa.gov/recalls?vin=$vin',
        nhtsaSiteReachable: true,
        vinCompletionVerified: true,
        checkedAt: '2026-12-02T17:16:00Z',
        agentMode: 'gemini (gemini-2.5-flash)',
        vehicleTitle: '2026 Lincoln Nautilus Reserve II',
        vehicle: DecodedVinVehicle(
          vin: vin,
          year: 2026,
          make: 'Lincoln',
          model: 'Nautilus',
          trim: 'Reserve II',
        ),
        queriedModels: const ['NAUTILUS'],
        hasRecalls: false,
        recallCount: 0,
        incompleteCount: 0,
        completeCount: 0,
        totalModelRecalls: 0,
        verdictHeadline:
            'No Open or Historical Recalls Found for 2026 Lincoln Nautilus Reserve II',
        geminiSummary:
            'Checked www.nhtsa.gov/recalls for VIN $vin: 0 active or historical safety recalls.',
        recommendedAction: 'No open NHTSA recalls found.',
        recalls: const [],
      );
    };

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: VinRecallScreen(
            status: SystemStatus(geminiConfigured: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Dropdown card is visible on VIN Recall Check page and starts collapsed
    expect(
      find.byKey(const ValueKey('other_dealer_recall_search_card')),
      findsOneWidget,
    );
    expect(
      find.text("Search Another Dealer's Inventory (Recall-Free)"),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('dealer_recall_make_input')),
      findsNothing,
    );

    // 2. Expand dropdown and verify all 4 fields: Make, Model, Trim Level, Dealership Website URL
    await tester.tap(
      find.byKey(const ValueKey('other_dealer_recall_dropdown_header')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('dealer_recall_make_input')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('dealer_recall_model_input')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('dealer_recall_trim_input')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('dealer_recall_website_input')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('dealer_recall_make_input')),
      'Lincoln',
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('dealer_recall_model_input')),
      'Nautilus',
    );
    await tester.tap(
      find.byKey(const ValueKey('dealer_lincoln_trim_chip_reserve_ii')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('dealer_recall_website_input')),
      'sheehylincoln.com',
    );
    await tester.pumpAndSettle();

    // 3. Run manual dealer recall-free search
    await tester.tap(
      find.byKey(const ValueKey('search_dealer_recall_free_button')),
    );
    await tester.pumpAndSettle();

    // Shows the 2 recall-free matching vehicles and does NOT list the excluded VIN in the recall-free list
    expect(
      find.byKey(const ValueKey('dealer_recall_free_vehicle_5LMPJ8K40TJ088101')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('dealer_recall_free_vehicle_5LMPJ8K42TJ088102')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('dealer_recall_free_vehicle_5LMPJ9K44TJ088999')),
      findsNothing,
    );
    expect(
      find.text('2 Recall-Free Lincoln Nautilus Reserve II'),
      findsOneWidget,
    );
    expect(find.text('\$60,450'), findsOneWidget);
    expect(find.text('\$62,190'), findsOneWidget);

    // 4. Tapping Inspect Full Recall Report loads the VIN into the main VIN checker
    await tester.ensureVisible(
      find.byKey(const ValueKey('dealer_recall_inspect_vin_5LMPJ8K40TJ088101')),
    );
    await tester.tap(
      find.byKey(const ValueKey('dealer_recall_inspect_vin_5LMPJ8K40TJ088101')),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        'No Open or Historical Recalls Found for 2026 Lincoln Nautilus Reserve II',
      ),
      findsOneWidget,
    );

    NhtsaRecallService.mockCheckHandler = null;
    NhtsaRecallService.mockNautilusHybridScanHandler = null;
    NhtsaRecallService.mockDealerInventoryRecallScanHandler = null;
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'Manual vs Automatic transmission parser classifies OEM strings accurately and LocalScoutEngine filters & prunes by transmission',
      () async {
    LocalScoutEngine.resetForTest();

    // 1. OEM string classification (including Automatic w/Manual Shift and Auto-Shift Manual)
    expect(
      NaturalLanguageVehicleParser.normalizeTransmissionSpec('manual'),
      'Manual',
    );
    expect(
      NaturalLanguageVehicleParser.normalizeTransmissionSpec('Automatic'),
      'Automatic',
    );
    expect(
      NaturalLanguageVehicleParser.classifyTransmissionString(
        '6-SPEED MANUAL (NSG370)',
      ),
      'Manual',
    );
    expect(
      NaturalLanguageVehicleParser.classifyTransmissionString(
        'Automatic w/Manual Shift',
      ),
      'Automatic',
    );
    expect(
      NaturalLanguageVehicleParser.classifyTransmissionString(
        'Auto-Shift Manual',
      ),
      'Automatic',
    );
    expect(
      NaturalLanguageVehicleParser.classifyTransmissionString(
        'Electronically controlled Continuously Variable Transmission (ECVT)',
      ),
      'Automatic',
    );

    // 2. Natural-language extraction ignores non-transmission uses of "manual"
    expect(
      NaturalLanguageVehicleParser.extractTransmissionFromText(
        'Looking for a Ford Mustang GT 6-speed manual under 55k',
      ),
      'Manual',
    );
    expect(
      NaturalLanguageVehicleParser.extractTransmissionFromText(
        'Ford Explorer with manual folding mirrors and owner\'s manual included',
      ),
      '',
    );

    // 3. LocalScoutEngine strictly filters Manual vs Automatic and prunes on criteria edit
    final mustangCandidates = <Map<String, dynamic>>[
      {
        'vin': '1FA6P8CF0R5400101',
        'stockNumber': 'M2401',
        'title': '2024 Ford Mustang GT Premium',
        'year': 2024,
        'make': 'Ford',
        'model': 'Mustang',
        'trim': 'GT Premium',
        'condition': 'New',
        'price': 51990.0,
        'location': 'Preston Ford of Denton',
        'drivetrain': 'RWD',
        'transmission': '6-SPEED MANUAL GETRAG TRANSMISSION',
        'highlights': ['Manual Transmission', '5.0L Coyote V8'],
      },
      {
        'vin': '1FA6P8CF2R5400102',
        'stockNumber': 'M2402',
        'title': '2024 Ford Mustang GT',
        'year': 2024,
        'make': 'Ford',
        'model': 'Mustang',
        'trim': 'GT',
        'condition': 'New',
        'price': 49450.0,
        'location': 'Preston Ford of Hurlock',
        'drivetrain': 'RWD',
        'transmission': '10-Speed Shiftable Automatic',
        'highlights': ['Remote Start'],
      },
      {
        'vin': '1FA6P8CF4R5400103',
        'stockNumber': 'M2403',
        'title': '2024 Ford Mustang EcoBoost',
        'year': 2024,
        'make': 'Ford',
        'model': 'Mustang',
        'trim': 'EcoBoost',
        'condition': 'New',
        'price': 36995.0,
        'location': 'Boulevard Ford of Lewes',
        'drivetrain': 'RWD',
        'transmission': 'Automatic w/Manual Shift',
        'highlights': ['Paddle Shifters'],
      },
    ];

    final manualRes = await LocalScoutEngine.createGuest(
      name: 'Carter Brooks',
      make: 'Ford',
      model: 'Mustang',
      transmission: 'Manual',
      mockCandidatesOverride: mustangCandidates,
    );
    expect(manualRes.guest.transmission, 'Manual');
    expect(manualRes.guest.targetVehicleLabel, contains('Manual'));
    expect(manualRes.matchesFound, 1);

    final initialLoaded =
        await LocalScoutEngine.getGuestWithMatches(manualRes.guest.id);
    expect(initialLoaded.matches.length, 1);
    expect(initialLoaded.matches.single.vin, '1FA6P8CF0R5400101');
    expect(
      initialLoaded.matches.single.transmission,
      '6-SPEED MANUAL GETRAG TRANSMISSION',
    );
    expect(
      initialLoaded.matches.single.matchedFeatures,
      contains('Manual Transmission'),
    );

    // Editing target from Manual -> Automatic prunes the manual car and returns the 2 automatics
    final targetId = initialLoaded.guest.effectiveTargets.single.id;
    final autoRes = await LocalScoutEngine.updateVehicleTargetOnGuest(
      guestId: manualRes.guest.id,
      targetId: targetId,
      make: 'Ford',
      model: 'Mustang',
      transmission: 'Automatic',
      mockCandidatesOverride: mustangCandidates,
    );
    expect(autoRes.guest.transmission, 'Automatic');
    expect(autoRes.matches.length, 2);
    expect(
      autoRes.matches.map((m) => m.vin).toSet(),
      {'1FA6P8CF2R5400102', '1FA6P8CF4R5400103'},
    );

    LocalScoutEngine.resetForTest();
  });

  testWidgets(
      'Guest & Vehicle page (HomeIntakeScreen) lets user choose Manual or Automatic transmission and syncs with Vehicle Specs & Edit Search',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedJson = jsonEncode({'schemaVersion': 2, 'guests': [], 'matches': []});
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedJson;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['json'] is String) {
            persistedJson = args['json'] as String;
          }
          return true;
        }
        return true;
      },
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1100);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    int createdCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeIntakeScreen(
            status: const SystemStatus(geminiConfigured: true),
            onGuestCreated: () => createdCount++,
            onOpenGuestMatches: (_) {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Primary Transmission dropdown is visible immediately on the Guest & Vehicle page
    final primaryTransDropdown =
        find.byKey(const ValueKey('transmission_dropdown_field'));
    expect(primaryTransDropdown, findsOneWidget);
    expect(find.text('Any Transmission'), findsOneWidget);

    // Choose Manual transmission
    await tester.tap(primaryTransDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manual').last);
    await tester.pumpAndSettle();

    // Understood Search Criteria banner immediately confirms Transmission: Manual
    expect(
      find.byKey(const ValueKey('parsed_natural_language_summary')),
      findsOneWidget,
    );
    expect(find.text('Transmission: Manual'), findsOneWidget);

    // 2. Expand Vehicle Specs dropdown and verify synced Transmission dropdown reflects Manual
    await tester.tap(find.byKey(const ValueKey('dropdown_vehicle_specs')));
    await tester.pumpAndSettle();
    final specsTransDropdown =
        find.byKey(const ValueKey('specs_transmission_dropdown_field'));
    expect(specsTransDropdown, findsOneWidget);

    // Switch to Automatic via Vehicle Specs dropdown and verify banner updates to Automatic
    await tester.ensureVisible(specsTransDropdown);
    await tester.tap(specsTransDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Automatic').last);
    await tester.pumpAndSettle();
    expect(find.text('Transmission: Automatic'), findsOneWidget);

    // Switch back to Manual via primary Quick Search dropdown and submit Guest & Vehicle form
    await tester.ensureVisible(
      find.byKey(const ValueKey('transmission_dropdown_field')),
    );
    await tester.tap(find.byKey(const ValueKey('transmission_dropdown_field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manual').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Guest Full Name *'),
      'Jordan Miles',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Make'),
      'Ford',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Model'),
      'Bronco',
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.text('Save Guest & Start Twice-Daily Search'),
    );
    await tester.tap(find.text('Save Guest & Start Twice-Daily Search'));
    await tester.pumpAndSettle();

    expect(createdCount, 1);
    final allGuests = await LocalScoutEngine.getAllGuests();
    final savedGuest =
        allGuests.firstWhere((g) => g.name == 'Jordan Miles');
    expect(savedGuest.transmission, 'Manual');
    expect(savedGuest.effectiveTargets.single.transmission, 'Manual');

    // 3. Render GuestMatchesScreen and verify Manual Trans. chip & Edit Search dialog
    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: savedGuest.id,
          onDataChanged: () {},
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Manual Trans.'), findsOneWidget);
    expect(find.text('Ford Bronco • Manual'), findsOneWidget);

    final editTargetBtn = find.byKey(
      ValueKey('edit_vehicle_target_${savedGuest.effectiveTargets.single.id}'),
    );
    await tester.tap(editTargetBtn);
    await tester.pumpAndSettle();

    final dialogTransDropdown =
        find.byKey(const ValueKey('dialog_transmission_dropdown'));
    expect(dialogTransDropdown, findsOneWidget);
    await tester.ensureVisible(dialogTransDropdown);
    await tester.tap(dialogTransDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Automatic').last);
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('submit_vehicle_criteria_button')),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Automatic Trans.'), findsOneWidget);
    expect(find.text('Ford Bronco • Automatic'), findsOneWidget);

    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'LocalScoutEngine.lookupInventoryByVinOrStock matches full VIN, partial last-8 VIN, and Stock Number across Preston inventory and external dealer websites',
      () async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, (call) async {
      if (call.method == 'readLocalStore') {
        return jsonEncode({
          'guests': [],
          'matches': [],
          'settings': {'calendarPromptDismissed': true},
        });
      }
      return true;
    });

    final mockPrestonCatalog = <Map<String, dynamic>>[
      {
        'vin': 'KMHLL4DG3TU311479',
        'stockNumber': 'H261095',
        'title': '2026 Hyundai Elantra SE',
        'year': 2026,
        'make': 'Hyundai',
        'model': 'Elantra',
        'trim': 'SE',
        'condition': 'New',
        'price': 23490.0,
        'msrp': 24890.0,
        'location': 'Preston Hyundai of Hurlock',
        'drivetrain': 'FWD',
        'transmission': 'Automatic',
        'exteriorColor': 'Fluid Metal',
      },
      {
        'vin': '5LMPJ8K40TJ088101',
        'stockNumber': 'L26042',
        'title': '2026 Lincoln Nautilus Reserve',
        'year': 2026,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Reserve II',
        'condition': 'New',
        'price': 64250.0,
        'location': 'Preston Lincoln',
        'drivetrain': 'AWD',
        'transmission': 'Automatic',
      },
    ];
    LocalScoutEngine.setMockPrestonCatalogForTest(mockPrestonCatalog);

    // 1. Exact 17-character VIN on Preston
    final byVin = await LocalScoutEngine.lookupInventoryByVinOrStock(
      query: 'KMHLL4DG3TU311479',
    );
    expect(byVin.isExternalDealer, isFalse);
    expect(byVin.dealershipName, 'Preston Automotive Group');
    expect(byVin.queryType, 'vin');
    expect(byVin.vehicles.length, 1);
    expect(byVin.vehicles.single.stockNumber, 'H261095');

    // 2. Last-8 partial VIN suffix on Preston
    final bySuffix = await LocalScoutEngine.lookupInventoryByVinOrStock(
      query: 'TU311479',
    );
    expect(bySuffix.vehicles.length, 1);
    expect(bySuffix.vehicles.single.vin, 'KMHLL4DG3TU311479');

    // 3. Stock Number with "# / Stock #" prefix and lowercase on Preston
    final byStock = await LocalScoutEngine.lookupInventoryByVinOrStock(
      query: 'Stock #h26-1095',
    );
    expect(byStock.queryType, 'stock');
    expect(byStock.vehicles.length, 1);
    expect(byStock.vehicles.single.vin, 'KMHLL4DG3TU311479');

    // 4. Non-existent Stock Number on Preston -> 0 results
    final miss = await LocalScoutEngine.lookupInventoryByVinOrStock(
      query: 'NOPE9999',
    );
    expect(miss.vehicles, isEmpty);

    // 5. External dealer lookup via dealerWebsiteUrl modifier
    ThirdPartyDealerService.mockInventoryFetcher = (url, guest) async {
      return (
        dealershipName: 'Koons Ford of Annapolis',
        vehicles: <Map<String, dynamic>>[
          {
            'vin': '1FT8W2BM6VED11696',
            'stockNumber': 'KF7788',
            'title': '2026 Ford F-250 XL SuperCab',
            'year': 2026,
            'make': 'Ford',
            'model': 'F-250',
            'trim': 'XL',
            'condition': 'New',
            'price': 54210.0,
            'location': 'Koons Ford of Annapolis',
            'drivetrain': '4WD',
            'transmission': 'Automatic',
          },
          {
            'vin': '1FTFW3L87SFA10001',
            'stockNumber': 'KF1001',
            'title': '2025 Ford F-150 XLT',
            'year': 2025,
            'make': 'Ford',
            'model': 'F-150',
            'trim': 'XLT',
            'condition': 'New',
            'price': 49900.0,
            'location': 'Koons Ford of Annapolis',
          },
        ],
      );
    };

    final extByStock = await LocalScoutEngine.lookupInventoryByVinOrStock(
      query: '#KF7788',
      dealerWebsiteUrl: 'koonsford.com',
    );
    expect(extByStock.isExternalDealer, isTrue);
    expect(extByStock.dealershipName, 'Koons Ford of Annapolis');
    expect(extByStock.websiteHostLabel, 'koonsford.com');
    expect(extByStock.vehicles.length, 1);
    expect(extByStock.vehicles.single.vin, '1FT8W2BM6VED11696');

    LocalScoutEngine.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'MainShellScreen exposes Page 5 (Inventory Search) and searches Preston inventory or a different dealer website via modifier button',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') return true;
        return true;
      },
    );

    LocalScoutEngine.setMockPrestonCatalogForTest(<Map<String, dynamic>>[
      {
        'vin': 'KMHLL4DG3TU311479',
        'stockNumber': 'H261095',
        'title': '2026 Hyundai Elantra SE',
        'year': 2026,
        'make': 'Hyundai',
        'model': 'Elantra',
        'trim': 'SE',
        'condition': 'New',
        'price': 23490.0,
        'msrp': 24890.0,
        'location': 'Preston Hyundai of Hurlock',
        'drivetrain': 'FWD',
        'transmission': 'Automatic',
        'exteriorColor': 'Fluid Metal',
      },
    ]);

    ThirdPartyDealerService.mockInventoryFetcher = (url, guest) async {
      return (
        dealershipName: 'Sheehy Lincoln of Gaithersburg',
        vehicles: <Map<String, dynamic>>[
          {
            'vin': '5LMPJ8K40TJ088101',
            'stockNumber': 'H261095',
            'title': '2026 Lincoln Nautilus Reserve II',
            'year': 2026,
            'make': 'Lincoln',
            'model': 'Nautilus',
            'trim': 'Reserve II',
            'condition': 'New',
            'price': 65995.0,
            'location': 'Sheehy Lincoln of Gaithersburg',
            'drivetrain': 'AWD',
            'transmission': 'Automatic',
            'exteriorColor': 'Diamond Red',
          },
        ],
      );
    };

    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // First verify mobile 390x844 collapsible hamburger menu opens Inventory Search cleanly with zero overflow
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    final hamburgerBtn =
        find.byKey(const ValueKey('mobile_hamburger_menu_button'));
    expect(hamburgerBtn, findsOneWidget);
    await tester.tap(hamburgerBtn);
    await tester.pumpAndSettle();

    expect(find.text('Inventory Search'), findsOneWidget);
    await tester.tap(find.text('Inventory Search'));
    await tester.pumpAndSettle();
    expect(find.text('Simple Inventory Search'), findsOneWidget);

    // Switch to wide desktop/Googlebook layout and run full Preston + Modifier workflow
    tester.view.physicalSize = const Size(1180, 860);
    await tester.pumpAndSettle();

    final queryField =
        find.byKey(const ValueKey('inventory_search_query_input'));
    final modifierBtn =
        find.byKey(const ValueKey('other_dealer_modifier_button'));
    final submitBtn =
        find.byKey(const ValueKey('inventory_search_submit_button'));

    expect(queryField, findsOneWidget);
    expect(modifierBtn, findsOneWidget);
    expect(
      find.byKey(const ValueKey('other_dealer_website_input')),
      findsNothing,
    );
    expect(find.text("Search Preston's Inventory"), findsOneWidget);

    // 1. Search Preston's inventory by Stock Number H261095
    await tester.enterText(queryField, 'H261095');
    await tester.pumpAndSettle();
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('inventory_result_card_KMHLL4DG3TU311479')),
      findsOneWidget,
    );
    expect(find.text('2026 Hyundai Elantra SE'), findsOneWidget);
    expect(find.text('Preston Hyundai of Hurlock'), findsOneWidget);

    // 2. Select the "Search Different Dealer Website" modifier button & search same Stock # on Sheehy Lincoln
    await tester.tap(modifierBtn);
    await tester.pumpAndSettle();

    final dealerUrlField =
        find.byKey(const ValueKey('other_dealer_website_input'));
    expect(dealerUrlField, findsOneWidget);
    expect(find.text('Search Dealer Website'), findsOneWidget);

    await tester.enterText(dealerUrlField, 'sheehylincoln.com');
    await tester.pumpAndSettle();
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('inventory_result_card_5LMPJ8K40TJ088101')),
      findsOneWidget,
    );
    expect(find.text('2026 Lincoln Nautilus Reserve II'), findsOneWidget);
    expect(find.text('Sheehy Lincoln of Gaithersburg'), findsOneWidget);

    // 3. Unselect modifier button -> hides external URL field & switches back to Preston's Inventory
    await tester.tap(modifierBtn);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('other_dealer_website_input')),
      findsNothing,
    );
    expect(find.text("Search Preston's Inventory"), findsOneWidget);

    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'ReadOnlyShareService encodes and decodes compact zero-login URLs with privacy toggles and Marked Vehicles scope',
      () {
    const sampleGuest = GuestProfile(
      id: 'g-share-1',
      name: 'Rhonda Vanvorst',
      phone: '(302) 555-0148',
      email: 'rhonda@example.com',
      condition: 'Pre-Owned',
      minYear: 2022,
      maxYear: 2024,
      make: 'Lincoln',
      model: 'Nautilus',
      trim: 'Reserve II',
      drivetrain: 'AWD',
      transmission: 'Automatic',
      maxPrice: 42000,
      notes: 'Internal target note: prefers Vista Roof',
      clientNotes: [
        GuestNote(
          id: 'n-1',
          text: 'Spoke on Tuesday — ready to test drive Saturday.',
          createdAt: '2026-12-02T14:00:00Z',
        ),
      ],
      createdAt: '2026-12-01T12:00:00Z',
    );

    const sampleMatches = <VehicleMatch>[
      VehicleMatch(
        id: 'm-1',
        guestId: 'g-share-1',
        vin: '5LMPJ8K40TJ088101',
        stockNumber: 'L26042',
        title: '2024 Lincoln Nautilus Reserve II',
        year: 2024,
        make: 'Lincoln',
        model: 'Nautilus',
        trim: 'Reserve II',
        condition: 'Certified Pre-Owned',
        price: 39850,
        msrp: 44900,
        location: 'Preston Lincoln',
        mileage: 14200,
        drivetrain: 'AWD',
        transmission: 'Automatic',
        exteriorColor: 'Infinite Black',
        listingUrl: 'https://www.prestonmotor.com/certified/Lincoln/5LMPJ8K40TJ088101.htm',
        foundAt: '2026-12-02T14:00:00Z',
        lastSeenAt: '2026-12-02T14:00:00Z',
        isSelectedCandidate: true,
      ),
      VehicleMatch(
        id: 'm-2',
        guestId: 'g-share-1',
        vin: '5LMPJ8K49RJ044220',
        stockNumber: 'L25911',
        title: '2023 Lincoln Nautilus Reserve I',
        year: 2023,
        make: 'Lincoln',
        model: 'Nautilus',
        trim: 'Reserve I',
        condition: 'Pre-Owned',
        price: 36400,
        location: 'Boulevard Ford Lincoln of Millsboro',
        mileage: 24100,
        drivetrain: 'AWD',
        transmission: 'Automatic',
        listingUrl: 'https://www.prestonmotor.com/used/Lincoln/5LMPJ8K49RJ044220.htm',
        foundAt: '2026-12-02T14:00:00Z',
        lastSeenAt: '2026-12-02T14:00:00Z',
        isSelectedCandidate: false,
      ),
    ];

    // 1. Privacy OFF: strips phone, email, target notes, and client notes
    final privatePayload = ReadOnlyShareService.buildGuestListPayload(
      items: [(guest: sampleGuest, matches: sampleMatches)],
      includeContactInfo: false,
      includeNotes: false,
    );
    final privateUrl = ReadOnlyShareService.buildPublicReadOnlyUrl(privatePayload);
    expect(privateUrl, startsWith(ReadOnlyShareService.publicWebAppBaseUrl));
    expect(privateUrl.contains('555-0148'), isFalse);
    expect(privateUrl.contains('rhonda@example.com'), isFalse);

    final decodedPrivate = ReadOnlyShareService.decodeTokenToPayload(privateUrl);
    expect(decodedPrivate, isNotNull);
    expect(decodedPrivate!.mode, 'guest_list');
    expect(decodedPrivate.includeContactInfo, isFalse);
    expect(decodedPrivate.includeNotes, isFalse);
    expect(decodedPrivate.guests.single.name, 'Rhonda Vanvorst');
    expect(decodedPrivate.guests.single.phone, isEmpty);
    expect(decodedPrivate.guests.single.email, isEmpty);
    expect(decodedPrivate.guests.single.notes, isEmpty);
    expect(decodedPrivate.guests.single.targets.single.notes, isEmpty);
    expect(decodedPrivate.guests.single.vehicles.length, 2);
    // Relative prestonmotor.com URL restored cleanly
    expect(
      decodedPrivate.guests.single.vehicles.first.listingUrl,
      'https://www.prestonmotor.com/certified/Lincoln/5LMPJ8K40TJ088101.htm',
    );

    // 2. Single Guest Marked-Only + Contact & Notes ON + #readonly= fragment support
    final markedPayload = ReadOnlyShareService.buildSingleGuestPayload(
      guest: sampleGuest,
      matches: sampleMatches,
      includeContactInfo: true,
      includeNotes: true,
      markedOnly: true,
    );
    final token = ReadOnlyShareService.encodePayloadToToken(markedPayload);
    final hashUrl = '${ReadOnlyShareService.publicWebAppBaseUrl}#readonly=$token';
    final decodedMarked = ReadOnlyShareService.decodeTokenToPayload(hashUrl);
    expect(decodedMarked, isNotNull);
    expect(decodedMarked!.isSingleGuest, isTrue);
    expect(decodedMarked.markedOnly, isTrue);
    expect(decodedMarked.includeContactInfo, isTrue);
    expect(decodedMarked.includeNotes, isTrue);
    expect(decodedMarked.guests.single.phone, '(302) 555-0148');
    expect(decodedMarked.guests.single.email, 'rhonda@example.com');
    expect(decodedMarked.guests.single.notes.single.text,
        contains('ready to test drive Saturday'));
    expect(decodedMarked.guests.single.vehicles.length, 1);
    expect(decodedMarked.guests.single.vehicles.single.vin, '5LMPJ8K40TJ088101');
  });

  testWidgets(
      'Share Read-Only Link works on Monitored Guests list and Guest Vehicle Matches page, supports privacy toggles, and opens ReadOnlySharedListScreen with zero login required',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String? lastClipboardText;

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map?;
          lastClipboardText = args?['text']?.toString();
          return null;
        }
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': lastClipboardText ?? ''};
        }
        return null;
      },
    );

    final seededStore = jsonEncode({
      'guests': [
        {
          'id': 'g-ro-1',
          'name': 'Devon Brooks',
          'phone': '(410) 555-0192',
          'email': 'dbrooks@example.com',
          'condition': 'New',
          'make': 'Ford',
          'model': 'Bronco',
          'trim': 'Big Bend',
          'drivetrain': '4WD',
          'transmission': 'Manual',
          'clientNotes': [
            {
              'id': 'cn-1',
              'text': 'Wants 7-speed manual crawler gear.',
              'createdAt': '2026-12-03T15:00:00Z',
            },
          ],
          'active': true,
          'createdAt': '2026-12-03T14:00:00Z',
        },
      ],
      'matches': [
        {
          'id': 'm-ro-1',
          'guestId': 'g-ro-1',
          'vin': '1FMDE5AH4SLA70001',
          'stockNumber': 'F26501',
          'title': '2025 Ford Bronco Big Bend',
          'year': 2025,
          'make': 'Ford',
          'model': 'Bronco',
          'trim': 'Big Bend',
          'condition': 'New',
          'price': 42990.0,
          'location': 'Preston Ford of Denton',
          'drivetrain': '4WD',
          'transmission': '7-Speed Manual',
          'foundAt': '2026-12-03T14:05:00Z',
          'lastSeenAt': '2026-12-03T14:05:00Z',
          'isSelectedCandidate': true,
        },
        {
          'id': 'm-ro-2',
          'guestId': 'g-ro-1',
          'vin': '1FMDE5AH6SLA70002',
          'stockNumber': 'F26502',
          'title': '2025 Ford Bronco Big Bend Sasquatch',
          'year': 2025,
          'make': 'Ford',
          'model': 'Bronco',
          'trim': 'Big Bend',
          'condition': 'New',
          'price': 47850.0,
          'location': 'Boulevard Ford of Georgetown',
          'drivetrain': '4WD',
          'transmission': '7-Speed Manual',
          'foundAt': '2026-12-03T14:05:00Z',
          'lastSeenAt': '2026-12-03T14:05:00Z',
          'isSelectedCandidate': false,
        },
      ],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return seededStore;
        return true;
      },
    );
    LocalScoutEngine.setMockWebsiteVinsVerifierForTest((_) async => null);

    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 900);

    // 1. Open Monitored Guests list & share read-only guest list link (privacy OFF by default)
    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Monitored Guests'));
    await tester.pumpAndSettle();

    final shareListBtn =
        find.byKey(const ValueKey('share_guest_list_readonly_button'));
    expect(shareListBtn, findsOneWidget);
    await tester.tap(shareListBtn);
    await tester.pumpAndSettle();

    expect(
      find.textContaining('no Google login or account required'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('copy_readonly_link_button')));
    await tester.pumpAndSettle();
    expect(lastClipboardText, isNotNull);
    final guestListReadOnlyUrl = lastClipboardText!;
    expect(guestListReadOnlyUrl, contains('?r=z2'));

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // 2. Open Devon Brooks's Vehicle Matches page & share Marked Vehicles Only with Contact + Notes toggled ON
    await tester.tap(find.text('Devon Brooks'));
    await tester.pumpAndSettle();

    final shareMatchesBtn =
        find.byKey(const ValueKey('share_guest_matches_readonly_button'));
    expect(shareMatchesBtn, findsOneWidget);
    await tester.tap(shareMatchesBtn);
    await tester.pumpAndSettle();

    // Switch scope to Marked Vehicles Only (1) and enable Contact Info + Client Notes
    await tester.tap(find.byKey(const ValueKey('share_scope_marked_only')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('share_toggle_include_contact')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('share_toggle_include_notes')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('copy_readonly_link_button')));
    await tester.pumpAndSettle();
    final markedSingleGuestUrl = lastClipboardText!;
    expect(markedSingleGuestUrl, isNot(equals(guestListReadOnlyUrl)));

    // 3. Simulate an unauthenticated recipient opening the Monitored Guests read-only URL (privacy OFF)
    ReadOnlyShareService.testInitialReadOnlyUrlOrToken = guestListReadOnlyUrl;
    await tester.pumpWidget(
      const PrestonGuestScoutApp(key: ValueKey('recipient_list_view')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ReadOnlySharedListScreen), findsOneWidget);
    expect(
      find.text('Read-Only Shared List • No Login Required'),
      findsOneWidget,
    );
    // Zero login / edit buttons shown
    expect(find.text('Sign in with Google'), findsNothing);
    expect(find.text('Sign in'), findsNothing);
    expect(find.text('Add Guest'), findsNothing);
    // Guest & matched vehicles visible, while private phone/email/notes are hidden
    expect(find.text('Devon Brooks'), findsOneWidget);
    expect(find.text('2025 Ford Bronco Big Bend'), findsOneWidget);
    expect(find.text('(410) 555-0192'), findsNothing);
    expect(find.textContaining('Wants 7-speed manual crawler gear'), findsNothing);

    // 4. Simulate opening the Single Guest Marked-Only URL (with Contact + Notes toggled ON)
    ReadOnlyShareService.testInitialReadOnlyUrlOrToken = markedSingleGuestUrl;
    await tester.pumpWidget(
      const PrestonGuestScoutApp(key: ValueKey('recipient_marked_view')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Devon Brooks • Marked Vehicles'), findsOneWidget);
    expect(find.text('(410) 555-0192'), findsOneWidget);
    expect(find.text('dbrooks@example.com'), findsOneWidget);
    expect(find.textContaining('Wants 7-speed manual crawler gear'), findsOneWidget);
    // Marked vehicle included, unmarked vehicle excluded
    expect(find.text('2025 Ford Bronco Big Bend'), findsOneWidget);
    expect(find.text('2025 Ford Bronco Big Bend Sasquatch'), findsNothing);

    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test(
      'NaturalLanguageVehicleParser parses explicit minPrice, natural-language minimum prices, and price ranges without colliding with years or mileage',
      () {
    // 1. Explicit minPrice shorthand (35 -> 35000) and full dollar amounts
    final shorthand = NaturalLanguageVehicleParser.parseCriteriaMap({
      'make': 'Ford',
      'model': 'F-150',
      'minPrice': 35,
    });
    expect(shorthand['minPrice'], 35000.0);
    expect(shorthand['maxPrice'], isNull);
    expect(
      NaturalLanguageVehicleParser.buildPreviewChips(shorthand),
      contains('Min Price: \$35,000'),
    );

    // 2. Natural-language minimum price phrases
    for (final entry in <String, double>{
      'Ford F-150 over \$35k': 35000.0,
      'Lincoln Nautilus above \$42,500': 42500.0,
      'Bronco at least 38k': 38000.0,
      'Explorer starting at \$30,000': 30000.0,
      'Mustang \$45k+': 45000.0,
    }.entries) {
      final parsed = NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': entry.key,
      });
      expect(
        parsed['minPrice'],
        entry.value,
        reason: 'Expected minPrice=${entry.value} for "${entry.key}"',
      );
      expect(parsed['maxPrice'], isNull, reason: 'Unexpected maxPrice for "${entry.key}"');
    }

    // 3. Natural-language price ranges + preview chip formatting
    final rangeParsed = NaturalLanguageVehicleParser.parseCriteriaMap({
      'notes': '2022-2024 Lincoln Nautilus AWD between \$32,000 and \$48,000 under 30,000 miles',
    });
    expect(rangeParsed['minYear'], 2022);
    expect(rangeParsed['maxYear'], 2024);
    expect(rangeParsed['minPrice'], 32000.0);
    expect(rangeParsed['maxPrice'], 48000.0);
    expect(rangeParsed['maxMileage'], 30000);
    expect(
      NaturalLanguageVehicleParser.buildPreviewChips(rangeParsed),
      contains('Price: \$32,000–\$48,000'),
    );

    final dashRange = NaturalLanguageVehicleParser.parseCriteriaMap({
      'notes': 'Ford F-150 XLT \$40k - \$55k',
    });
    expect(dashRange['minPrice'], 40000.0);
    expect(dashRange['maxPrice'], 55000.0);

    // 4. Inverted explicit minPrice > maxPrice swaps cleanly so range stays valid
    final inverted = NaturalLanguageVehicleParser.parseCriteriaMap({
      'make': 'Ford',
      'model': 'Bronco',
      'minPrice': 55000,
      'maxPrice': 40000,
    });
    expect(inverted['minPrice'], 40000.0);
    expect(inverted['maxPrice'], 55000.0);

    // 5. Mileage phrases like "over 25k miles" or "under 30,000 miles" do NOT set minPrice/maxPrice
    final mileageOnly = NaturalLanguageVehicleParser.parseCriteriaMap({
      'notes': '2021-2024 Ford Explorer under 30,000 miles',
    });
    expect(mileageOnly['minPrice'], isNull);
    expect(mileageOnly['maxPrice'], isNull);
    expect(mileageOnly['maxMileage'], 30000);
  });

  test(
      'LocalScoutEngine enforces minPrice floor, prunes cheaper stored matches on search edit, and preserves minPrice in ReadOnlyShareService',
      () async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    final inventory = <Map<String, dynamic>>[
      {
        'vin': '1FTFW1E50RFA00001',
        'stockNumber': 'P1001',
        'title': '2024 Ford F-150 XL Work Truck',
        'year': 2024,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XL',
        'condition': 'Pre-Owned',
        'price': 31500.0,
        'location': 'Preston Ford of Hurlock',
        'drivetrain': '4WD',
      },
      {
        'vin': '1FTFW1E50RFA00002',
        'stockNumber': 'P1002',
        'title': '2025 Ford F-150 XLT 302A',
        'year': 2025,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 46900.0,
        'location': 'Preston Ford of Denton',
        'drivetrain': '4WD',
      },
      {
        'vin': '1FTFW1E50RFA00003',
        'stockNumber': 'P1003',
        'title': '2026 Ford F-150 Platinum',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'Platinum',
        'condition': 'New',
        'price': 74900.0,
        'location': 'Boulevard Ford of Lewes',
        'drivetrain': '4WD',
      },
      {
        'vin': '1FTFW1E50RFA00004',
        'stockNumber': 'P1004',
        'title': '2025 Ford F-150 Unpriced Unit',
        'year': 2025,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'STX',
        'condition': 'New',
        'price': 0.0,
        'msrp': 0.0,
        'location': 'Preston Ford West',
        'drivetrain': '4WD',
      },
    ];

    // 1. Search with minPrice = $40,000 -> excludes $31,500 XL and unpriced $0 unit, keeps $46,900 XLT + $74,900 Platinum
    final created = await LocalScoutEngine.createGuest(
      name: 'Taylor Price',
      make: 'Ford',
      model: 'F-150',
      minPrice: 40000,
      mockCandidatesOverride: inventory,
    );
    expect(created.guest.minPrice, 40000.0);
    expect(created.guest.maxPrice, isNull);
    expect(created.matchesFound, 2);

    final initialDetail =
        await LocalScoutEngine.getGuestWithMatches(created.guest.id);
    expect(
      initialDetail.matches.map((m) => m.vin).toSet(),
      equals({'1FTFW1E50RFA00002', '1FTFW1E50RFA00003'}),
    );

    // 2. Raise minPrice to $60,000 via updateVehicleTargetOnGuest -> prunes $46,900 XLT, leaves $74,900 Platinum
    final targetId = created.guest.effectiveTargets.first.id;
    final raised = await LocalScoutEngine.updateVehicleTargetOnGuest(
      guestId: created.guest.id,
      targetId: targetId,
      make: 'Ford',
      model: 'F-150',
      minPrice: 60000,
      maxPrice: 80000,
      mockCandidatesOverride: inventory,
    );
    expect(raised.guest.minPrice, 60000.0);
    expect(raised.guest.maxPrice, 80000.0);
    expect(raised.matches.map((m) => m.vin).toList(), ['1FTFW1E50RFA00003']);

    // 3. ReadOnlyShareService round-trips minPrice & maxPrice cleanly
    final sharePayload = ReadOnlyShareService.buildSingleGuestPayload(
      guest: raised.guest,
      matches: raised.matches,
      includeContactInfo: false,
      includeNotes: false,
    );
    final shareUrl = ReadOnlyShareService.buildPublicReadOnlyUrl(sharePayload);
    final decodedShare = ReadOnlyShareService.decodeTokenToPayload(shareUrl);
    expect(decodedShare, isNotNull);
    expect(decodedShare!.guests.single.targets.single.minPrice, 60000.0);
    expect(decodedShare.guests.single.targets.single.maxPrice, 80000.0);

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'HomeIntakeScreen and Edit Search dialog expose Min Price inputs, show live price preview chips, and render price range badges',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 1100);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeIntakeScreen(
            status: const SystemStatus(geminiConfigured: true),
            onGuestCreated: () {},
            onOpenGuestMatches: (_) {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final minPriceField = find.byKey(const ValueKey('intake_min_price_field'));
    final maxPriceField = find.byKey(const ValueKey('intake_max_price_field'));
    expect(minPriceField, findsOneWidget);
    expect(maxPriceField, findsOneWidget);

    // Enter Min Price = 35000 -> live preview chip shows "Min Price: $35,000"
    await tester.enterText(minPriceField, '35000');
    await tester.pumpAndSettle();

    final summaryBox =
        find.byKey(const ValueKey('parsed_natural_language_summary'));
    expect(summaryBox, findsOneWidget);
    expect(
      find.descendant(
        of: summaryBox,
        matching: find.text('Min Price: \$35,000'),
      ),
      findsOneWidget,
    );

    // Enter Max Price = 55000 -> live preview chip combines to "Price: $35,000–$55,000"
    await tester.enterText(maxPriceField, '55000');
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: summaryBox,
        matching: find.text('Price: \$35,000–\$55,000'),
      ),
      findsOneWidget,
    );

    // Create a guest with minPrice & verify GuestMatchesScreen + Edit Search dialog pre-populate Min Price Budget
    final seeded = await LocalScoutEngine.createGuest(
      name: 'Jordan Vance',
      make: 'Lincoln',
      model: 'Nautilus',
      minPrice: 45000,
      maxPrice: 65000,
      mockCandidatesOverride: const [
        {
          'vin': '5LMPJ8KA8RJ810001',
          'stockNumber': 'L8001',
          'title': '2025 Lincoln Nautilus Reserve',
          'year': 2025,
          'make': 'Lincoln',
          'model': 'Nautilus',
          'trim': 'Reserve',
          'condition': 'New',
          'price': 56400.0,
          'location': 'Preston Lincoln',
          'drivetrain': 'AWD',
        },
      ],
    );
    LocalScoutEngine.setMockWebsiteVinsVerifierForTest((_) async => null);

    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: seeded.guest.id,
          onDataChanged: () {},
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('\$45,000–\$65,000'), findsOneWidget);

    final targetId = seeded.guest.effectiveTargets.first.id;
    await tester.tap(find.byKey(ValueKey('edit_vehicle_target_$targetId')));
    await tester.pumpAndSettle();

    final dialogMinField = tester.widget<TextField>(
      find.byKey(const ValueKey('dialog_min_price_input')),
    );
    final dialogMaxField = tester.widget<TextField>(
      find.byKey(const ValueKey('dialog_max_price_input')),
    );
    expect(dialogMinField.controller?.text, '45000');
    expect(dialogMaxField.controller?.text, '65000');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'Locked-in Android OAuth Client ID, reverse-DNS redirect URI, and permanent keystore SHA-1 are pre-configured out of the box',
      (WidgetTester tester) async {
    expect(
      OAuthDefaults.builtInAndroidClientId,
      '950017495663-lgkkbscu7c4fnvod8bh64ji68ksoqe2k.apps.googleusercontent.com',
    );
    expect(
      OAuthDefaults.kConfiguredAndroidSigningSha1,
      'B8:7A:2C:C7:D7:FF:EF:D1:74:0E:A2:B5:36:2E:84:E3:3A:22:85:DC',
    );
    expect(
      OAuthDefaults.reverseDnsRedirectUriForClientId(
        OAuthDefaults.builtInAndroidClientId,
      ),
      'com.googleusercontent.apps.950017495663-lgkkbscu7c4fnvod8bh64ji68ksoqe2k:/oauth2redirect',
    );

    final sync = GoogleDriveSyncService.instance;
    expect(sync.hasGlobalAndroidOAuthClientId, isTrue);
    expect(
      sync.globalAndroidOAuthClientId,
      '950017495663-lgkkbscu7c4fnvod8bh64ji68ksoqe2k.apps.googleusercontent.com',
    );
    expect(
      sync.effectiveNativeOAuthClientId,
      '950017495663-lgkkbscu7c4fnvod8bh64ji68ksoqe2k.apps.googleusercontent.com',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GoogleAccountSyncDialog(onSynced: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Pre-configured for all users — no OAuth setup required'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Advanced OAuth Override (Optional — Pre-Configured for All Users)',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
      'GuestMatchesScreen AppBar renders text-only Edit Search, Add Vehicle, and Search Now buttons without overlapping Back and Share on narrow phone screens',
      (WidgetTester tester) async {
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return '{}';
        return true;
      },
    );

    LocalScoutEngine.resetForTest();
    LocalScoutEngine.setMockWebsiteVinsVerifierForTest((_) async => null);

    final seeded = await LocalScoutEngine.createGuest(
      name: 'Marcus Vance',
      phone: '(410) 555-0177',
      email: 'mvance.fleet@example.com',
      condition: 'New',
      make: 'Ford',
      model: 'F-250',
      trim: 'XL',
      maxPrice: 60000,
      mockCandidatesOverride: const [],
    );

    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                key: const ValueKey('push_matches_page'),
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute<void>(
                      builder: (_) => GuestMatchesScreen(
                        guestId: seeded.guest.id,
                        onDataChanged: () {},
                        onSelectMatch: (_, _) {},
                      ),
                    ),
                  );
                },
                child: const Text('Open Matches'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('push_matches_page')));
    await tester.pumpAndSettle();

    final editBtn = find.byKey(const ValueKey('appbar_edit_search_button'));
    final addBtn = find.byKey(const ValueKey('appbar_add_vehicle_button'));
    final searchBtn = find.byKey(const ValueKey('appbar_search_now_button'));

    expect(editBtn, findsOneWidget);
    expect(addBtn, findsOneWidget);
    expect(searchBtn, findsOneWidget);

    // None of the three AppBar text buttons should contain an Icon widget
    expect(
      find.descendant(of: editBtn, matching: find.byType(Icon)),
      findsNothing,
    );
    expect(
      find.descendant(of: addBtn, matching: find.byType(Icon)),
      findsNothing,
    );
    expect(
      find.descendant(of: searchBtn, matching: find.byType(Icon)),
      findsNothing,
    );

    final backFinder = find.byType(BackButton);
    final shareFinder =
        find.byKey(const ValueKey('share_guest_matches_readonly_button'));
    expect(backFinder, findsOneWidget);
    expect(shareFinder, findsOneWidget);

    final backRect = tester.getRect(backFinder);
    final shareRect = tester.getRect(shareFinder);
    expect(backRect.overlaps(shareRect), isFalse);
    expect(shareRect.left, greaterThanOrEqualTo(backRect.right));

    // Tapping BackButton works cleanly without any hit-test overlap
    await tester.tap(backFinder);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('push_matches_page')), findsOneWidget);

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'signInWithHostedWebBridge completes OAuth via pre-authorized sending2obi-888.github.io mobile_sso.html and enforces state match',
      () async {
    final redirectCtrl = StreamController<String>.broadcast();
    Uri? capturedLaunchUri;

    final okRes = await signInWithHostedWebBridge(
      webClientId: OAuthDefaults.builtInWebClientId,
      bridgeBaseUrl: 'https://sending2obi-888.github.io/preston-guest-scout/',
      driveScope: GoogleDriveSyncService.defaultDriveScope,
      redirectStream: redirectCtrl.stream,
      pollPendingRedirect: () async => null,
      isCanceled: () => false,
      loginHint: 'obi@prestonmotor.com',
      customLauncherForTest: (uri) async {
        capturedLaunchUri = uri;
        final st = uri.queryParameters['state'] ?? '';
        Future<void>.microtask(() {
          redirectCtrl.add(
            'prestonscout://oauth2redirect?access_token=ya29.test_token_123&expires_in=3599&state=$st',
          );
        });
        return true;
      },
    );

    expect(capturedLaunchUri, isNotNull);
    expect(
      capturedLaunchUri!.toString(),
      startsWith(
        'https://sending2obi-888.github.io/preston-guest-scout/mobile_sso.html?',
      ),
    );
    expect(
      capturedLaunchUri!.queryParameters['client_id'],
      '950017495663-me7m8thd9sf9mssvcaga1ceqbacf7r0o.apps.googleusercontent.com',
    );
    expect(okRes['signedIn'], isTrue);
    expect(okRes['accessToken'], 'ya29.test_token_123');
    expect(okRes['authMethod'], 'web_gis_sso');

    // Mismatched state is rejected
    final badStateRes = await signInWithHostedWebBridge(
      webClientId: OAuthDefaults.builtInWebClientId,
      bridgeBaseUrl: 'https://sending2obi-888.github.io/preston-guest-scout/',
      driveScope: GoogleDriveSyncService.defaultDriveScope,
      redirectStream: redirectCtrl.stream,
      pollPendingRedirect: () async => null,
      isCanceled: () => false,
      customLauncherForTest: (uri) async {
        Future<void>.microtask(() {
          redirectCtrl.add(
            'prestonscout://oauth2redirect?access_token=ya29.test_token_123&expires_in=3599&state=wrong_state',
          );
        });
        return true;
      },
    );
    expect(badStateRes['signedIn'], isFalse);
    expect(badStateRes['error'], contains('state mismatch'));

    await redirectCtrl.close();
  });

  test(
      'NaturalLanguageVehicleParser classifies Car/SUV/Truck/Van, extracts natural-language vehicle types without false positives, and renders Type preview chip',
      () {
    // Normalization & Cosmos BodyType facet queries
    expect(NaturalLanguageVehicleParser.normalizeVehicleTypeSpec('Car'), 'Car');
    expect(
        NaturalLanguageVehicleParser.normalizeVehicleTypeSpec('sedan'), 'Car');
    expect(
        NaturalLanguageVehicleParser.normalizeVehicleTypeSpec('Coupe'), 'Car');
    expect(NaturalLanguageVehicleParser.normalizeVehicleTypeSpec('SUV'), 'SUV');
    expect(NaturalLanguageVehicleParser.normalizeVehicleTypeSpec('crossover'),
        'SUV');
    expect(NaturalLanguageVehicleParser.normalizeVehicleTypeSpec('Truck'),
        'Truck');
    expect(
        NaturalLanguageVehicleParser.normalizeVehicleTypeSpec('pickup truck'),
        'Truck');
    expect(NaturalLanguageVehicleParser.normalizeVehicleTypeSpec('Van'), 'Van');
    expect(
        NaturalLanguageVehicleParser.normalizeVehicleTypeSpec('cargo van'),
        'Van');
    expect(
        NaturalLanguageVehicleParser.normalizeVehicleTypeSpec('minivan'), 'Van');
    expect(NaturalLanguageVehicleParser.normalizeVehicleTypeSpec('Any'), 'Any');
    expect(NaturalLanguageVehicleParser.normalizeVehicleTypeSpec(''), 'Any');

    expect(
      NaturalLanguageVehicleParser.vehicleTypeToCosmosBodyTypeQuery('Car'),
      'Sedan,Coupe,Hatchback,Convertible',
    );
    expect(
      NaturalLanguageVehicleParser.vehicleTypeToCosmosBodyTypeQuery('SUV'),
      'SUV,Crossover',
    );
    expect(
      NaturalLanguageVehicleParser.vehicleTypeToCosmosBodyTypeQuery('Truck'),
      'Truck - Crew Cab,Truck - Extended Cab,Truck - Regular Cab',
    );
    expect(
      NaturalLanguageVehicleParser.vehicleTypeToCosmosBodyTypeQuery('Van'),
      'Van,Minivan,Cargo Van',
    );

    // Vehicle classification including edge cases (Mustang vs Mach-E, Santa Cruz vs Santa Fe, 1-char DMS bodyStyle 'C')
    expect(
      NaturalLanguageVehicleParser.classifyVehicleType({
        'make': 'Ford',
        'model': 'Mustang',
        'title': '2025 Ford Mustang GT Premium',
      }),
      'Car',
    );
    expect(
      NaturalLanguageVehicleParser.classifyVehicleType({
        'make': 'Ford',
        'model': 'Mustang Mach-E',
        'title': '2025 Ford Mustang Mach-E Premium',
      }),
      'SUV',
    );
    expect(
      NaturalLanguageVehicleParser.classifyVehicleType({
        'make': 'Hyundai',
        'model': 'ELANTRA',
        'bodyType': '',
        'bodyStyle': 'C',
        'title': '2025 Hyundai ELANTRA SEL',
      }),
      'Car',
    );
    expect(
      NaturalLanguageVehicleParser.classifyVehicleType({
        'make': 'Hyundai',
        'model': 'VENUE',
        'bodyType': '',
        'bodyStyle': 'C',
        'title': '2025 Hyundai VENUE Limited',
      }),
      'SUV',
    );
    expect(
      NaturalLanguageVehicleParser.classifyVehicleType({
        'make': 'Hyundai',
        'model': 'Santa Cruz',
        'title': '2025 Hyundai Santa Cruz XRT',
      }),
      'Truck',
    );
    expect(
      NaturalLanguageVehicleParser.classifyVehicleType({
        'make': 'Hyundai',
        'model': 'Santa Fe',
        'title': '2025 Hyundai Santa Fe Calligraphy',
      }),
      'SUV',
    );
    expect(
      NaturalLanguageVehicleParser.classifyVehicleType({
        'make': 'Toyota',
        'model': 'Corolla Cross',
        'title': '2024 Toyota Corolla Cross XLE',
      }),
      'SUV',
    );
    expect(
      NaturalLanguageVehicleParser.classifyVehicleType({
        'make': 'Ford',
        'model': 'Transit',
        'title': '2025 Ford Transit-250 Cargo',
      }),
      'Van',
    );

    // Natural-language extraction & false-positive prevention
    final suvParsed = NaturalLanguageVehicleParser.parseCriteriaMap({
      'notes': 'AWD SUV under \$40k',
    });
    expect(suvParsed['vehicleType'], 'SUV');
    expect(suvParsed['drivetrain'], 'AWD');
    expect(suvParsed['maxPrice'], 40000.0);
    expect(
      NaturalLanguageVehicleParser.buildPreviewChips(suvParsed),
      contains('Type: SUV'),
    );

    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': '4WD pickup truck under \$55k',
      })['vehicleType'],
      'Truck',
    );
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': 'commercial cargo van',
      })['vehicleType'],
      'Van',
    );
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': 'fuel efficient sedan under \$28k',
      })['vehicleType'],
      'Car',
    );
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': 'used car under \$20k',
      })['vehicleType'],
      'Car',
    );

    // Ensure Apple CarPlay / Carfax / "new car: Ford Explorer" do NOT misfire as 'Car'
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': 'Ford Explorer with Apple CarPlay and clean Carfax',
      })['vehicleType'],
      'Any',
    );
    expect(
      NaturalLanguageVehicleParser.parseCriteriaMap({
        'notes': 'looking for a new car: Ford Explorer XLT',
      })['vehicleType'],
      'Any',
    );
  });

  test(
      'LocalScoutEngine filters by vehicleType (Car, SUV, Truck, Van), prunes non-matching stored matches on edit, and round-trips vehicleType via ReadOnlyShareService',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    LocalScoutEngine.resetForTest();

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({'guests': [], 'matches': []});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, (call) async {
      if (call.method == 'readLocalStore') return persistedStore;
      if (call.method == 'writeLocalStore') {
        final args = call.arguments as Map?;
        if (args != null && args['storeJson'] is String) {
          persistedStore = args['storeJson'] as String;
        }
        return true;
      }
      return true;
    });

    const mixedInventory = [
      {
        'vin': 'KMHLN4DG0RU700001',
        'stockNumber': 'H7001',
        'title': '2025 Hyundai Elantra SEL',
        'year': 2025,
        'make': 'Hyundai',
        'model': 'Elantra',
        'trim': 'SEL',
        'bodyType': 'Sedan',
        'bodyStyle': '4dr Car',
        'condition': 'New',
        'price': 24850.0,
        'location': 'Preston Hyundai',
        'drivetrain': 'FWD',
      },
      {
        'vin': '5LMPJ8KA8RJ700002',
        'stockNumber': 'L7002',
        'title': '2025 Lincoln Nautilus Reserve',
        'year': 2025,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Reserve',
        'bodyType': 'SUV',
        'bodyStyle': 'Sport Utility',
        'condition': 'New',
        'price': 56900.0,
        'location': 'Preston Lincoln',
        'drivetrain': 'AWD',
      },
      {
        'vin': '1FTFW1E50RF700003',
        'stockNumber': 'F7003',
        'title': '2025 Ford F-150 XLT',
        'year': 2025,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'bodyType': 'Truck - Crew Cab',
        'bodyStyle': 'Crew Cab Pickup',
        'condition': 'New',
        'price': 52400.0,
        'location': 'Preston Ford',
        'drivetrain': '4WD',
      },
      {
        'vin': '1FTBR1C80RK700004',
        'stockNumber': 'V7004',
        'title': '2025 Ford Transit-250 Cargo Van',
        'year': 2025,
        'make': 'Ford',
        'model': 'Transit',
        'trim': 'Base',
        'bodyType': 'Cargo Van',
        'bodyStyle': '3dr Cargo Van',
        'condition': 'New',
        'price': 49800.0,
        'location': 'Preston Commercial',
        'drivetrain': 'RWD',
      },
    ];

    // 1. Start with Any vehicleType under $70k -> matches all 4 types (Car, SUV, Truck, Van)
    final created = await LocalScoutEngine.createGuest(
      name: 'Morgan Fleet',
      vehicleType: 'Any',
      maxPrice: 70000,
      mockCandidatesOverride: mixedInventory,
    );
    expect(created.guest.vehicleType, 'Any');
    expect(created.matchesFound, 4);

    // 2. Edit search to vehicleType = 'SUV' -> prunes Car, Truck, Van, keeping only Lincoln Nautilus
    final targetId = created.guest.effectiveTargets.first.id;
    final suvOnly = await LocalScoutEngine.updateVehicleTargetOnGuest(
      guestId: created.guest.id,
      targetId: targetId,
      vehicleType: 'SUV',
      maxPrice: 70000,
      mockCandidatesOverride: mixedInventory,
    );
    expect(suvOnly.guest.vehicleType, 'SUV');
    expect(
      suvOnly.matches.map((m) => m.vin).toList(),
      ['5LMPJ8KA8RJ700002'],
    );

    // 3. Edit search to vehicleType = 'Van' -> matches only Ford Transit Cargo Van
    final vanOnly = await LocalScoutEngine.updateVehicleTargetOnGuest(
      guestId: created.guest.id,
      targetId: targetId,
      vehicleType: 'Van',
      maxPrice: 70000,
      mockCandidatesOverride: mixedInventory,
    );
    expect(vanOnly.guest.vehicleType, 'Van');
    expect(
      vanOnly.matches.map((m) => m.vin).toList(),
      ['1FTBR1C80RK700004'],
    );

    // 4. ReadOnlyShareService round-trips vehicleType ('vt')
    final sharePayload = ReadOnlyShareService.buildSingleGuestPayload(
      guest: vanOnly.guest,
      matches: vanOnly.matches,
      includeContactInfo: false,
      includeNotes: false,
    );
    final shareUrl = ReadOnlyShareService.buildPublicReadOnlyUrl(sharePayload);
    final decoded = ReadOnlyShareService.decodeTokenToPayload(shareUrl);
    expect(decoded, isNotNull);
    expect(decoded!.guests.single.targets.single.vehicleType, 'Van');

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'HomeIntakeScreen and Edit Search dialog expose Vehicle Type (Car, SUV, Truck, Van) controls and render Type chips',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 1100);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeIntakeScreen(
            status: const SystemStatus(geminiConfigured: true),
            onGuestCreated: () {},
            onOpenGuestMatches: (_) {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final vehicleTypeDropdown =
        find.byKey(const ValueKey('vehicle_type_dropdown_field'));
    expect(vehicleTypeDropdown, findsOneWidget);

    await tester.tap(vehicleTypeDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUV').last);
    await tester.pumpAndSettle();

    final summaryBox =
        find.byKey(const ValueKey('parsed_natural_language_summary'));
    expect(summaryBox, findsOneWidget);
    expect(
      find.descendant(
        of: summaryBox,
        matching: find.text('Type: SUV'),
      ),
      findsOneWidget,
    );

    // Seed a guest with vehicleType: 'Truck' and verify GuestMatchesScreen chip + Edit Search dialog pre-selection
    final seeded = await LocalScoutEngine.createGuest(
      name: 'Casey Trucker',
      vehicleType: 'Truck',
      maxPrice: 60000,
      mockCandidatesOverride: const [
        {
          'vin': '1FTFW1E50RF710099',
          'stockNumber': 'T1099',
          'title': '2025 Ford F-150 XLT',
          'year': 2025,
          'make': 'Ford',
          'model': 'F-150',
          'trim': 'XLT',
          'bodyType': 'Truck - Crew Cab',
          'condition': 'New',
          'price': 51900.0,
          'location': 'Preston Ford',
          'drivetrain': '4WD',
        },
      ],
    );
    LocalScoutEngine.setMockWebsiteVinsVerifierForTest((_) async => null);

    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: seeded.guest.id,
          onDataChanged: () {},
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Type: Truck'), findsOneWidget);

    final targetId = seeded.guest.effectiveTargets.first.id;
    await tester.tap(find.byKey(ValueKey('edit_vehicle_target_$targetId')));
    await tester.pumpAndSettle();

    final segmented = tester.widget<SegmentedButton<String>>(
      find.byKey(const ValueKey('dialog_vehicle_type_segmented')),
    );
    expect(segmented.selected, equals({'Truck'}));

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'Exported read-only links use ultra-compact ?r=z2 compression, preserve Vehicle Type & legacy z1_ backwards compatibility, and auto-shorten to ~20-char links',
      (WidgetTester tester) async {
    ReadOnlyShareService.resetForTest();

    const guest = GuestProfile(
      id: '8f7e6d5c-4b3a-2918-7654-3210fedcba98',
      name: 'Marcus Vance',
      phone: '(410) 555-0177',
      email: 'mvance@example.com',
      condition: 'New',
      vehicleType: 'Truck',
      minYear: 2026,
      maxYear: 2026,
      make: 'Ford',
      model: 'F-250',
      trim: 'XL',
      drivetrain: '4WD',
      maxPrice: 60000,
      createdAt: '2026-12-06T12:00:00Z',
    );

    const samplePhotoHashes = <String>[
      '9a4f1c82e7b03d65a129c84e57f0b31d',
      '3e72b904d16ca58f04e8127b9c3a65f0',
      '7c15d83ea9204f6b81d3059ca47e28b6',
      'b4086f19c27da35e9061f842d73bc5a9',
      '5d93a27f81e40c6b2957a38fd104e6c2',
      'e16c490b73f82a5d6810c934b27fa58e',
    ];

    final matches = List<VehicleMatch>.generate(
      6,
      (i) => VehicleMatch(
        id: 'match-$i',
        guestId: guest.id,
        vin: '1FT7X2BA0TED1000$i',
        stockNumber: 'F2610$i',
        title: '2026 Ford F-250 XL',
        year: 2026,
        make: 'Ford',
        model: 'F-250',
        trim: 'XL',
        condition: 'New',
        price: 52400.0 + i * 500,
        location: 'Preston Ford of Hurlock',
        mileage: 12,
        drivetrain: '4WD',
        transmission: '10-Speed Automatic',
        exteriorColor: 'Oxford White',
        photoUrl:
            'https://pictures.dealer.com/p/prestonmotor/081$i/${samplePhotoHashes[i]}x.jpg',
        listingUrl:
            'https://www.prestonmotor.com/new/Ford/2026-Ford-F-250-1FT7X2BA0TED1000$i.htm',
        matchedFeatures: const ['4WD', 'Under \$60,000', 'SuperCab'],
        allHighlights: const ['7.3L V8 Godzilla', 'Trailer Brake Controller'],
        foundAt: '2026-12-06T12:05:00Z',
        lastSeenAt: '2026-12-06T12:05:00Z',
        isSelectedCandidate: i < 2,
      ),
    );

    final legacyStyleVehicles = matches
        .map((m) => ReadOnlySharedVehicle.fromVehicleMatch(
              m,
              includePhotoAndHighlights: true,
            ))
        .toList();
    final legacyPayload = ReadOnlySharedListPayload(
      version: 1,
      mode: 'single_guest',
      title: 'Marcus Vance • Vehicle Matches',
      sharedAt: '2026-12-06T12:10:00.000Z',
      includeContactInfo: false,
      includeNotes: false,
      guests: [
        ReadOnlySharedGuest(
          id: guest.id,
          name: guest.name,
          targets: [
            ReadOnlySharedTarget.fromVehicleTarget(
              guest.effectiveTargets.first,
              includeNotes: false,
            ),
          ],
          totalMatchCount: matches.length,
          selectedCandidateCount: 2,
          vehicles: legacyStyleVehicles,
        ),
      ],
    );
    final legacyToken =
        ReadOnlyShareService.encodePayloadToLegacyV1Token(legacyPayload);
    final legacyUrl =
        '${ReadOnlyShareService.publicWebAppBaseUrl}?readonly=$legacyToken';

    final newPayload = ReadOnlyShareService.buildSingleGuestPayload(
      guest: guest,
      matches: matches,
      includeContactInfo: false,
      includeNotes: false,
    );
    final newCompactUrl =
        ReadOnlyShareService.buildPublicReadOnlyUrl(newPayload);

    // 1. New self-contained ?r=z2 URL is >50% shorter than legacy ?readonly=z1_ URL
    expect(newCompactUrl, contains('?r=z2'));
    expect(newCompactUrl.length, lessThan((legacyUrl.length * 0.50).round()));

    // 2. Both new ?r=z2 URL and legacy ?readonly=z1_ URL decode losslessly (including vehicleType)
    final decodedNew = ReadOnlyShareService.decodeTokenToPayload(newCompactUrl);
    expect(decodedNew, isNotNull);
    expect(decodedNew!.title, 'Marcus Vance • Vehicle Matches');
    expect(decodedNew.guests.single.targets.single.vehicleType, 'Truck');
    expect(decodedNew.guests.single.vehicles.length, 6);
    expect(
      decodedNew.guests.single.vehicles.first.listingUrl,
      'https://www.prestonmotor.com/new/Ford/2026-Ford-F-250-1FT7X2BA0TED10000.htm',
    );
    expect(
      decodedNew.guests.single.vehicles.first.title,
      '2026 Ford F-250 XL',
    );

    final decodedLegacy = ReadOnlyShareService.decodeTokenToPayload(legacyUrl);
    expect(decodedLegacy, isNotNull);
    expect(decodedLegacy!.guests.single.vehicles.length, 6);

    // 3. ShareReadOnlyLinkDialog automatically shortens exported link to ~20-char short URL
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map?)?['text']?.toString();
          return null;
        }
        return null;
      },
    );

    ReadOnlyShareService.mockUrlShortenerForTest = (longUrl) async {
      expect(longUrl, contains('?r=z2'));
      return 'https://is.gd/pgs777';
    };

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShareReadOnlyLinkDialog.forSingleGuest(
            guest: guest,
            matches: matches,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('https://is.gd/pgs777'), findsOneWidget);
    expect(find.text('Short Link • 20 chars'), findsOneWidget);

    final copyBtn = find.byKey(const ValueKey('copy_readonly_link_button'));
    await tester.ensureVisible(copyBtn);
    await tester.pumpAndSettle();
    await tester.tap(copyBtn);
    await tester.pumpAndSettle();
    expect(copiedText, 'https://is.gd/pgs777');

    ReadOnlyShareService.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test(
      'LocalScoutEngine.lookupInventoryByVinOrStock supports natural-language queries like "honda passport" and rich trim/price filters across Preston and external dealers',
      () async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, (call) async {
      if (call.method == 'readLocalStore') {
        return jsonEncode({
          'guests': [],
          'matches': [],
          'settings': {'calendarPromptDismissed': true},
        });
      }
      return true;
    });

    LocalScoutEngine.setMockPrestonCatalogForTest(<Map<String, dynamic>>[
      {
        'vin': '5FNYF8H55PB012345',
        'stockNumber': 'P24881',
        'title': '2023 Honda Passport EX-L AWD',
        'year': 2023,
        'make': 'Honda',
        'model': 'Passport',
        'trim': 'EX-L',
        'condition': 'Pre-Owned',
        'price': 32990.0,
        'mileage': 21450,
        'location': 'Preston Ford of Hurlock',
        'drivetrain': 'AWD',
        'transmission': 'Automatic',
        'exteriorColor': 'Platinum White Pearl',
      },
      {
        'vin': '5FNYF8H69RB054321',
        'stockNumber': 'P25102',
        'title': '2024 Honda Passport Black Edition AWD',
        'year': 2024,
        'make': 'Honda',
        'model': 'Passport',
        'trim': 'Black Edition',
        'condition': 'Certified Pre-Owned',
        'price': 39450.0,
        'mileage': 11800,
        'location': 'Preston Mazda',
        'drivetrain': 'AWD',
        'transmission': 'Automatic',
        'exteriorColor': 'Sonic Gray Pearl',
      },
      {
        'vin': '5FNYG1H71RB099999',
        'stockNumber': 'P25999',
        'title': '2024 Honda Pilot TrailSport AWD',
        'year': 2024,
        'make': 'Honda',
        'model': 'Pilot',
        'trim': 'TrailSport',
        'condition': 'Pre-Owned',
        'price': 41900.0,
        'mileage': 15200,
        'location': 'Preston Hyundai',
        'drivetrain': 'AWD',
        'transmission': 'Automatic',
        'exteriorColor': 'Diffused Sky Blue',
      },
      {
        'vin': '1FMSK8DH0RGA77777',
        'stockNumber': 'F26777',
        'title': '2024 Ford Explorer XLT 4WD',
        'year': 2024,
        'make': 'Ford',
        'model': 'Explorer',
        'trim': 'XLT',
        'condition': 'Pre-Owned',
        'price': 33800.0,
        'mileage': 18400,
        'location': 'Preston Ford',
        'drivetrain': '4WD',
        'transmission': 'Automatic',
        'exteriorColor': 'Oxford White',
      },
    ]);

    // 1. Search "honda passport" -> matches both Honda Passports, excludes Honda Pilot & Ford Explorer
    final passportRes = await LocalScoutEngine.lookupInventoryByVinOrStock(
      naturalLanguageQuery: 'honda passport',
    );
    expect(passportRes.queryType, 'natural_language');
    expect(passportRes.isExternalDealer, isFalse);
    expect(passportRes.parsedCriteriaChips, contains('Make: Honda'));
    expect(passportRes.parsedCriteriaChips, contains('Model: Passport'));
    expect(passportRes.vehicles.length, 2);
    expect(
      passportRes.vehicles.map((v) => v.vin),
      containsAll(['5FNYF8H55PB012345', '5FNYF8H69RB054321']),
    );

    // 2. Search "honda passport under $35k" -> strictly filters to the $32,990 EX-L
    final under35k = await LocalScoutEngine.lookupInventoryByVinOrStock(
      naturalLanguageQuery: 'honda passport under \$35k',
    );
    expect(under35k.vehicles.length, 1);
    expect(under35k.vehicles.single.vin, '5FNYF8H55PB012345');

    // 3. Search "honda passport black edition" -> matches Sonic Gray Black Edition without false black exterior color filter
    final blackEdition = await LocalScoutEngine.lookupInventoryByVinOrStock(
      naturalLanguageQuery: 'honda passport black edition',
    );
    expect(blackEdition.vehicles.length, 1);
    expect(blackEdition.vehicles.single.vin, '5FNYF8H69RB054321');

    // 4. External dealer modifier with natural-language search
    ThirdPartyDealerService.mockInventoryFetcher = (url, guest) async {
      expect(guest.make, 'Honda');
      expect(guest.model, 'Passport');
      return (
        dealershipName: 'Pohanka Honda of Salisbury',
        vehicles: <Map<String, dynamic>>[
          {
            'vin': '5FNYF8H62SB011111',
            'stockNumber': 'PH1111',
            'title': '2025 Honda Passport TrailSport AWD',
            'year': 2025,
            'make': 'Honda',
            'model': 'Passport',
            'trim': 'TrailSport',
            'condition': 'New',
            'price': 45450.0,
            'location': 'Pohanka Honda of Salisbury',
            'drivetrain': 'AWD',
            'transmission': 'Automatic',
          },
          {
            'vin': '2HKRS4H74SH522222',
            'stockNumber': 'PH2222',
            'title': '2025 Honda CR-V EX-L AWD',
            'year': 2025,
            'make': 'Honda',
            'model': 'CR-V',
            'trim': 'EX-L',
            'condition': 'New',
            'price': 36900.0,
            'location': 'Pohanka Honda of Salisbury',
            'drivetrain': 'AWD',
            'transmission': 'Automatic',
          },
        ],
      );
    };

    final extRes = await LocalScoutEngine.lookupInventoryByVinOrStock(
      naturalLanguageQuery: 'honda passport',
      dealerWebsiteUrl: 'pohankahondaofsalisbury.com',
    );
    expect(extRes.isExternalDealer, isTrue);
    expect(extRes.dealershipName, 'Pohanka Honda of Salisbury');
    expect(extRes.vehicles.length, 1);
    expect(extRes.vehicles.single.vin, '5FNYF8H62SB011111');

    ThirdPartyDealerService.resetMocksForTest();
    LocalScoutEngine.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'Page 5 InventorySearchScreen natural-language search field previews criteria chips and finds "honda passport" on Preston and external dealer websites',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') {
          return jsonEncode({
            'guests': [],
            'matches': [],
            'settings': {'calendarPromptDismissed': true},
          });
        }
        return true;
      },
    );

    LocalScoutEngine.setMockPrestonCatalogForTest(<Map<String, dynamic>>[
      {
        'vin': '5FNYF8H55PB012345',
        'stockNumber': 'P24881',
        'title': '2023 Honda Passport EX-L AWD',
        'year': 2023,
        'make': 'Honda',
        'model': 'Passport',
        'trim': 'EX-L',
        'condition': 'Pre-Owned',
        'price': 32990.0,
        'mileage': 21450,
        'location': 'Preston Ford of Hurlock',
        'drivetrain': 'AWD',
        'transmission': 'Automatic',
        'exteriorColor': 'Platinum White Pearl',
      },
      {
        'vin': '5FNYG1H71RB099999',
        'stockNumber': 'P25999',
        'title': '2024 Honda Pilot TrailSport AWD',
        'year': 2024,
        'make': 'Honda',
        'model': 'Pilot',
        'trim': 'TrailSport',
        'condition': 'Pre-Owned',
        'price': 41900.0,
        'location': 'Preston Hyundai',
      },
    ]);

    ThirdPartyDealerService.mockInventoryFetcher = (url, guest) async {
      return (
        dealershipName: 'Pohanka Honda of Salisbury',
        vehicles: <Map<String, dynamic>>[
          {
            'vin': '5FNYF8H62SB011111',
            'stockNumber': 'PH1111',
            'title': '2025 Honda Passport TrailSport AWD',
            'year': 2025,
            'make': 'Honda',
            'model': 'Passport',
            'trim': 'TrailSport',
            'condition': 'New',
            'price': 45450.0,
            'location': 'Pohanka Honda of Salisbury',
            'drivetrain': 'AWD',
            'transmission': 'Automatic',
          },
        ],
      );
    };

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1180, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: InventorySearchScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final nlField =
        find.byKey(const ValueKey('inventory_natural_language_input'));
    final submitBtn =
        find.byKey(const ValueKey('inventory_search_submit_button'));
    expect(nlField, findsOneWidget);

    // 1. Type "honda passport" -> live Understood Search Criteria chips appear immediately
    await tester.enterText(nlField, 'honda passport');
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('inventory_nl_preview_chips')),
      findsOneWidget,
    );
    expect(find.text('Understood Search Criteria'), findsOneWidget);
    expect(find.text('Make: Honda'), findsOneWidget);
    expect(find.text('Model: Passport'), findsOneWidget);

    // 2. Submit -> matches ONLY the 2023 Honda Passport EX-L AWD (not the Honda Pilot)
    await tester.ensureVisible(submitBtn);
    await tester.pumpAndSettle();
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('inventory_result_card_5FNYF8H55PB012345')),
      findsOneWidget,
    );
    expect(find.text('2023 Honda Passport EX-L AWD'), findsOneWidget);
    expect(find.text('2024 Honda Pilot TrailSport AWD'), findsNothing);

    // 3. Toggle "Search Different Dealer Website" modifier and search "honda passport" externally
    final modifierBtn =
        find.byKey(const ValueKey('other_dealer_modifier_button'));
    await tester.ensureVisible(modifierBtn);
    await tester.pumpAndSettle();
    await tester.tap(modifierBtn);
    await tester.pumpAndSettle();

    final dealerUrlField =
        find.byKey(const ValueKey('other_dealer_website_input'));
    await tester.enterText(dealerUrlField, 'pohankahondaofsalisbury.com');
    await tester.pumpAndSettle();

    await tester.ensureVisible(submitBtn);
    await tester.pumpAndSettle();
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('inventory_result_card_5FNYF8H62SB011111')),
      findsOneWidget,
    );
    expect(find.text('2025 Honda Passport TrailSport AWD'), findsOneWidget);
    expect(find.text('Pohanka Honda of Salisbury'), findsOneWidget);

    ThirdPartyDealerService.resetMocksForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'GuestMatchesScreen and ReadOnlySharedListScreen sort Vehicle Matches by Date Found (Newest First and Oldest First)',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    LocalScoutEngine.setMockWebsiteVinsVerifierForTest((_) async => null);

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    final persistedStore = jsonEncode({
      'guests': [
        {
          'id': 'g-date-sort-1',
          'name': 'Derek Hollows',
          'condition': 'Any',
          'make': 'Ford',
          'model': 'F-150',
          'createdAt': '2026-11-28T10:00:00Z',
        },
      ],
      'matches': [
        // Highest matchScore (98), found middle date (Dec 3)
        {
          'id': 'm-mid',
          'guestId': 'g-date-sort-1',
          'vin': '1FTFW1E50SFA20002',
          'stockNumber': 'F20002',
          'title': '2025 Ford F-150 Lariat MidDate',
          'year': 2025,
          'make': 'Ford',
          'model': 'F-150',
          'trim': 'Lariat',
          'condition': 'New',
          'price': 58900.0,
          'location': 'Preston Ford',
          'matchScore': 98,
          'foundAt': '2026-12-03T14:00:00Z',
          'lastSeenAt': '2026-12-08T14:00:00Z',
        },
        // Lower matchScore (91), found oldest date (Nov 29)
        {
          'id': 'm-oldest',
          'guestId': 'g-date-sort-1',
          'vin': '1FTFW1E50SFA10001',
          'stockNumber': 'F10001',
          'title': '2025 Ford F-150 XLT OldestDate',
          'year': 2025,
          'make': 'Ford',
          'model': 'F-150',
          'trim': 'XLT',
          'condition': 'New',
          'price': 49500.0,
          'location': 'Preston Ford of Hurlock',
          'matchScore': 91,
          'foundAt': '2026-11-29T07:30:00Z',
          'lastSeenAt': '2026-12-08T14:00:00Z',
        },
        // Lowest matchScore (87), found newest date (Dec 8)
        {
          'id': 'm-newest',
          'guestId': 'g-date-sort-1',
          'vin': '1FTFW1E50SFA30003',
          'stockNumber': 'F30003',
          'title': '2026 Ford F-150 STX NewestDate',
          'year': 2026,
          'make': 'Ford',
          'model': 'F-150',
          'trim': 'STX',
          'condition': 'New',
          'price': 46200.0,
          'location': 'Preston Ford of Denton',
          'matchScore': 87,
          'foundAt': '2026-12-08T14:00:00Z',
          'lastSeenAt': '2026-12-08T14:00:00Z',
        },
      ],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        return true;
      },
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 1600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: 'g-date-sort-1',
          onDataChanged: () {},
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    double topY(String title) => tester.getTopLeft(find.text(title)).dy;

    // Default sort is Best Match (score desc): MidDate (98) -> OldestDate (91) -> NewestDate (87)
    expect(
      topY('2025 Ford F-150 Lariat MidDate'),
      lessThan(topY('2025 Ford F-150 XLT OldestDate')),
    );
    expect(
      topY('2025 Ford F-150 XLT OldestDate'),
      lessThan(topY('2026 Ford F-150 STX NewestDate')),
    );

    // 1. Tap quick "Date Found" chip -> sorts Date Found: Newest First (Dec 8 -> Dec 3 -> Nov 29)
    final quickDateChip =
        find.byKey(const ValueKey('quick_sort_date_found_chip'));
    expect(quickDateChip, findsOneWidget);
    await tester.tap(quickDateChip);
    await tester.pumpAndSettle();

    expect(find.text('Date Found: Newest'), findsOneWidget);
    expect(find.text('Sort: Date Found (Newest)'), findsOneWidget);
    expect(
      topY('2026 Ford F-150 STX NewestDate'),
      lessThan(topY('2025 Ford F-150 Lariat MidDate')),
    );
    expect(
      topY('2025 Ford F-150 Lariat MidDate'),
      lessThan(topY('2025 Ford F-150 XLT OldestDate')),
    );

    // 2. Open Sort menu and pick "Date Found: Oldest First" (Nov 29 -> Dec 3 -> Dec 8)
    final sortBtn = find.byKey(const ValueKey('guest_matches_sort_button'));
    await tester.tap(sortBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sort_menu_date_found_asc')));
    await tester.pumpAndSettle();

    expect(find.text('Date Found: Oldest'), findsOneWidget);
    expect(find.text('Sort: Date Found (Oldest)'), findsOneWidget);
    expect(
      topY('2025 Ford F-150 XLT OldestDate'),
      lessThan(topY('2025 Ford F-150 Lariat MidDate')),
    );
    expect(
      topY('2025 Ford F-150 Lariat MidDate'),
      lessThan(topY('2026 Ford F-150 STX NewestDate')),
    );

    // 3. Verify exported ?r=z2 read-only payload preserves foundAt and ReadOnlySharedListScreen sorts by Date Found
    final pair = (await LocalScoutEngine.getAllGuestsWithMatches()).single;
    final sharedPayload = ReadOnlyShareService.buildSingleGuestPayload(
      guest: pair.guest,
      matches: pair.matches,
      includeContactInfo: false,
      includeNotes: false,
    );
    final encodedUrl = ReadOnlyShareService.buildPublicReadOnlyUrl(sharedPayload);
    final decodedPayload =
        ReadOnlyShareService.decodeTokenToPayload(encodedUrl)!;

    await tester.pumpWidget(
      MaterialApp(
        home: ReadOnlySharedListScreen(
          payload: decodedPayload,
          isLocalPreview: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester
        .tap(find.byKey(const ValueKey('readonly_sort_date_found_desc')));
    await tester.pumpAndSettle();
    expect(
      topY('2026 Ford F-150 STX NewestDate'),
      lessThan(topY('2025 Ford F-150 Lariat MidDate')),
    );
    expect(
      topY('2025 Ford F-150 Lariat MidDate'),
      lessThan(topY('2025 Ford F-150 XLT OldestDate')),
    );

    await tester
        .tap(find.byKey(const ValueKey('readonly_sort_date_found_asc')));
    await tester.pumpAndSettle();
    expect(
      topY('2025 Ford F-150 XLT OldestDate'),
      lessThan(topY('2025 Ford F-150 Lariat MidDate')),
    );

    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'Expired Google login shows a top "Your login has expired" banner upon opening the app and prompts 1-tap Log In Again',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.setMockWebsiteVinsVerifierForTest((_) async => null);

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    const authChannel = MethodChannel('com.prestonmotor.scout/google_auth');

    // Seed an expired Google login session (expiresAtMs 2 hours in the past)
    final expiredAtMs =
        DateTime.now().subtract(const Duration(hours: 2)).millisecondsSinceEpoch;
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {
        'calendarPromptDismissed': true,
        'googleAuthSession': {
          'signedIn': true,
          'email': 'obi@prestonmotor.com',
          'displayName': 'Obi Onyeador',
          'accessToken': 'expired-access-token-xyz',
          'expiresAtMs': expiredAtMs,
          'authMethod': 'web_gis_sso',
        },
      },
    });

    int interactiveSignInCalls = 0;

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      authChannel,
      (call) async {
        if (call.method == 'getSigningInfo') {
          return <String, dynamic>{
            'packageName': 'com.prestonmotor.preston_guest_scout',
            'sha1': OAuthDefaults.kConfiguredAndroidSigningSha1,
            'savedEmail': 'obi@prestonmotor.com',
          };
        }
        if (call.method == 'silentSignIn') {
          // Simulate silent renewal unable to renew expired session -> requires user re-login
          return <String, dynamic>{'signedIn': false};
        }
        if (call.method == 'signInWithGoogle') {
          interactiveSignInCalls++;
          return <String, dynamic>{
            'signedIn': true,
            'email': 'obi@prestonmotor.com',
            'displayName': 'Obi Onyeador',
            'accessToken': 'fresh-valid-token-999',
            'expiresAtMs': DateTime.now()
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'authMethod': 'native_google_sso',
          };
        }
        return null;
      },
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1360, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    // 1. Upon opening the app with an expired login, the top Login Expired banner & AppBar indicator appear
    expect(GoogleDriveSyncService.instance.isSessionExpired, isTrue);
    expect(GoogleDriveSyncService.instance.isSignedIn, isFalse);
    expect(
      find.byKey(const ValueKey('login_expired_banner')),
      findsOneWidget,
    );
    expect(find.text('Your login has expired'), findsOneWidget);
    expect(
      find.textContaining('obi@prestonmotor.com'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('login_expired_banner_login_button')),
      findsOneWidget,
    );
    expect(find.text('Log In Again'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('appbar_expired_login_button')),
      findsOneWidget,
    );

    // 2. Dismissing temporarily hides the top banner while keeping AppBar "Login Expired • Log In" active,
    //    and reopening/foregrounding (`queryDriveOnAppOpen`) re-surfaces the banner
    await tester.tap(
      find.byKey(const ValueKey('login_expired_banner_dismiss_button')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('login_expired_banner')), findsNothing);
    expect(
      find.byKey(const ValueKey('appbar_expired_login_button')),
      findsOneWidget,
    );

    // Tapping the AppBar expired-login button also shows the expired banner inside GoogleAccountSyncDialog
    await tester.tap(find.byKey(const ValueKey('appbar_expired_login_button')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('dialog_login_expired_banner')),
      findsOneWidget,
    );
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    // Foreground/reopen re-surfaces the top banner until the user logs back in
    await GoogleDriveSyncService.instance.queryDriveOnAppOpen();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('login_expired_banner')),
      findsOneWidget,
    );

    // 3. Tap "Log In Again" directly on the banner -> triggers Google Sign-In and clears the expired banner
    await tester.tap(
      find.byKey(const ValueKey('login_expired_banner_login_button')),
    );
    await tester.pumpAndSettle();

    expect(interactiveSignInCalls, 1);
    expect(GoogleDriveSyncService.instance.isSignedIn, isTrue);
    expect(GoogleDriveSyncService.instance.isSessionExpired, isFalse);
    expect(find.byKey(const ValueKey('login_expired_banner')), findsNothing);
    expect(find.text('Obi • Drive Synced'), findsOneWidget);

    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(authChannel, null);
  });

  testWidgets(
      'Vehicle Matches screen Recall Watch button monitors active recalls without a fix and automatically sends notification + adds calendar call appointment once recall has a fix',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    const notifChannel = MethodChannel('com.prestonmotor.scout/notifications');
    const calendarChannel = MethodChannel('com.prestonmotor.scout/calendar');

    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });
    final postedNativeNotifications = <Map<String, dynamic>>[];
    final createdNativeCalendarEvents = <Map<String, dynamic>>[];

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      notifChannel,
      (call) async {
        if (call.method == 'areNotificationsEnabled' ||
            call.method == 'requestNotificationPermission') {
          return true;
        }
        if (call.method == 'showMatchNotification') {
          postedNativeNotifications.add(
            Map<String, dynamic>.from(call.arguments as Map),
          );
          return true;
        }
        return null;
      },
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      calendarChannel,
      (call) async {
        if (call.method == 'hasCalendarPermission' ||
            call.method == 'requestCalendarPermission') {
          return true;
        }
        if (call.method == 'createSameDayCallEvent') {
          createdNativeCalendarEvents.add(
            Map<String, dynamic>.from(call.arguments as Map),
          );
          return <String, dynamic>{
            'created': true,
            'eventId': 'android-cal-recall-901',
            'provider': 'android_calendar_provider',
          };
        }
        return null;
      },
    );

    await CalendarService.instance.initialize();
    await MatchNotificationService.instance.initialize(onTapNotification: (_) {});

    const recallVin = '5LM5J7XC0TGL30303';
    const cleanVin = '5LM5J7XC0TGL40404';

    final unitWithRecall = <String, dynamic>{
      'vin': recallVin,
      'stockNumber': 'L3030',
      'title': '2026 Lincoln Nautilus Hybrid Reserve',
      'year': 2026,
      'make': 'Lincoln',
      'model': 'Nautilus',
      'trim': 'Reserve',
      'condition': 'New',
      'price': 64900.0,
      'location': 'Boulevard Lincoln Lewes',
      'drivetrain': 'AWD',
    };
    final unitClean = <String, dynamic>{
      'vin': cleanVin,
      'stockNumber': 'L4040',
      'title': '2026 Lincoln Nautilus Premiere',
      'year': 2026,
      'make': 'Lincoln',
      'model': 'Nautilus',
      'trim': 'Premiere',
      'condition': 'New',
      'price': 54500.0,
      'location': 'Preston Lincoln of Hurlock',
      'drivetrain': 'AWD',
    };

    final created = await LocalScoutEngine.createGuest(
      name: 'Hannah Brooks',
      phone: '(302) 555-0192',
      email: 'hannah@example.com',
      make: 'Lincoln',
      model: 'Nautilus',
      mockCandidatesOverride: [unitWithRecall, unitClean],
    );
    expect(created.matchesFound, 2);

    // Clear initial match-found calendar events if any so we cleanly track Recall Watch events
    await LocalScoutEngine.clearCalendarEvents();
    createdNativeCalendarEvents.clear();
    postedNativeNotifications.clear();

    // Initially: recallVin has an active incomplete recall WITHOUT a fix (remedyAvailable: false)
    bool recallFixPublished = false;
    NhtsaRecallService.mockCheckHandler = (String vin) async {
      if (vin == cleanVin) {
        return VinRecallCheckResult(
          id: 'chk-clean',
          vin: cleanVin,
          nhtsaUrl: 'https://www.nhtsa.gov/recalls?vin=$cleanVin',
          checkedAt: DateTime.now().toUtc().toIso8601String(),
          vehicleTitle: '2026 Lincoln Nautilus Premiere',
          vehicle: const DecodedVinVehicle(
            vin: cleanVin,
            year: 2026,
            make: 'Lincoln',
            model: 'Nautilus',
          ),
          hasRecalls: false,
          recallCount: 0,
          incompleteCount: 0,
          completeCount: 0,
          verdictHeadline: '0 Open Recalls',
          geminiSummary: 'No active recalls.',
          recommendedAction: 'Ready for delivery.',
          recalls: const [],
        );
      }

      return VinRecallCheckResult(
        id: 'chk-recall',
        vin: recallVin,
        nhtsaUrl: 'https://www.nhtsa.gov/recalls?vin=$recallVin',
        checkedAt: DateTime.now().toUtc().toIso8601String(),
        vehicleTitle: '2026 Lincoln Nautilus Hybrid Reserve',
        vehicle: const DecodedVinVehicle(
          vin: recallVin,
          year: 2026,
          make: 'Lincoln',
          model: 'Nautilus',
        ),
        hasRecalls: true,
        recallCount: 1,
        incompleteCount: 1,
        completeCount: 0,
        verdictHeadline: '1 Incomplete Recall',
        geminiSummary: recallFixPublished
            ? 'Manufacturer remedy software update is now available.'
            : 'Manufacturer remedy is currently under development.',
        recommendedAction: recallFixPublished
            ? 'Schedule dealer software remedy and call guest.'
            : 'Hold on Recall Watch until remedy is released.',
        recalls: [
          NhtsaRecallCampaign(
            campaignNumber: '26V688000',
            oemRecallNumber: '26S75',
            manufacturer: 'Ford Motor Company',
            component: 'HYBRID PROPULSION / POWERTRAIN CONTROL MODULE',
            summary: 'Software calibration recall on hybrid powertrain.',
            remedy: recallFixPublished
                ? 'Dealers will update the powertrain control module software free of charge.'
                : 'Remedy is not yet available.',
            completionStatus:
                recallFixPublished ? 'incomplete' : 'incomplete_no_remedy',
            remedyAvailable: recallFixPublished,
          ),
        ],
      );
    };

    LocalScoutEngine.setMockWebsiteVinsVerifierForTest((vins) async {
      return <String, Map<String, dynamic>>{
        recallVin: unitWithRecall,
        cleanVin: unitClean,
      };
    });

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 2200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          guestId: created.guest.id,
          onDataChanged: () {},
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Both vehicle cards display the "Recall Watch" button
    final rwBtnRecallVin =
        find.byKey(const ValueKey('toggle_recall_watch_$recallVin'));
    final rwBtnCleanVin =
        find.byKey(const ValueKey('toggle_recall_watch_$cleanVin'));
    expect(rwBtnRecallVin, findsOneWidget);
    expect(rwBtnCleanVin, findsOneWidget);
    expect(find.text('Recall Watch'), findsNWidgets(2));

    // 1. Place the recall-free vehicle on Recall Watch -> No Active Recall badge, 0 alerts & 0 calendar calls
    await tester.ensureVisible(rwBtnCleanVin);
    await tester.pumpAndSettle();
    await tester.tap(rwBtnCleanVin);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('recall_watch_badge_$cleanVin')),
      findsOneWidget,
    );
    expect(find.text('ON RECALL WATCH • NO ACTIVE RECALL'), findsOneWidget);
    expect(postedNativeNotifications, isEmpty);
    expect(createdNativeCalendarEvents, isEmpty);

    // 2. Place the vehicle with an active no-fix recall on Recall Watch -> Waiting for Fix badge, 0 premature alerts
    await tester.ensureVisible(rwBtnRecallVin);
    await tester.pumpAndSettle();
    await tester.tap(rwBtnRecallVin);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('recall_watch_badge_$recallVin')),
      findsOneWidget,
    );
    expect(find.text('ON RECALL WATCH • WAITING FOR FIX'), findsOneWidget);
    expect(
      find.textContaining('Active Recall (26V688000 / OEM #26S75)'),
      findsOneWidget,
    );
    expect(postedNativeNotifications, isEmpty);
    expect(createdNativeCalendarEvents, isEmpty);

    // 3. Re-scanning while fix is still unavailable preserves Recall Watch state without firing premature alerts
    await LocalScoutEngine.runSearchForSingleGuest(
      created.guest.id,
      slotLabel: '7:30 AM Daily Search',
      mockCandidatesOverride: [unitWithRecall, unitClean],
    );
    expect(postedNativeNotifications, isEmpty);
    expect(createdNativeCalendarEvents, isEmpty);

    // 4. Now NHTSA / Lincoln publishes the recall fix! Next scheduled or manual check triggers notification + calendar call!
    recallFixPublished = true;
    await LocalScoutEngine.runSearchForSingleGuest(
      created.guest.id,
      slotLabel: '2:00 PM Daily Search',
      mockCandidatesOverride: [unitWithRecall, unitClean],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          key: UniqueKey(),
          guestId: created.guest.id,
          onDataChanged: () {},
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Card updates to RECALL FIX AVAILABLE • CALL SCHEDULED and button shows "Recall Watch • Fix Ready"
    expect(
      find.text('RECALL FIX AVAILABLE • CALL SCHEDULED'),
      findsOneWidget,
    );
    expect(find.text('Recall Watch • Fix Ready'), findsOneWidget);

    // Verify OS + In-App Notification was sent to user
    final recallAlerts = MatchNotificationService.instance.notifications
        .where((n) => n.isRecallFixAlert)
        .toList();
    expect(recallAlerts.length, 1);
    expect(
      recallAlerts.first.message,
      'Hannah Brooks - Recall Fix Available - Lincoln Nautilus',
    );
    expect(recallAlerts.first.vin, recallVin);
    expect(postedNativeNotifications.length, 1);
    expect(
      postedNativeNotifications.first['alertType'],
      'recall_fix_available',
    );
    expect(
      postedNativeNotifications.first['title'],
      'Hannah Brooks - Recall Fix Available - Lincoln Nautilus',
    );

    // Verify Appointment to Call the Guest was added to the Calendar
    final calEvents = CalendarService.instance.events;
    expect(calEvents.length, 1);
    expect(
      calEvents.first.title,
      'Call Hannah Brooks — Recall Fix Available: Lincoln Nautilus',
    );
    expect(calEvents.first.description, contains('Hannah Brooks'));
    expect(calEvents.first.description, contains('(302) 555-0192'));
    expect(calEvents.first.description, contains(recallVin));
    expect(calEvents.first.description, contains('26V688000'));
    expect(createdNativeCalendarEvents.length, 1);
    expect(
      createdNativeCalendarEvents.first['title'],
      'Call Hannah Brooks — Recall Fix Available: Lincoln Nautilus',
    );

    // 5. Subsequent Recall Watch checks deduplicate and never spam duplicate notifications or calendar appointments
    final secondEvalCount = await LocalScoutEngine.evaluateActiveRecallWatches(
      guestId: created.guest.id,
      force: true,
    );
    expect(secondEvalCount, 0);
    expect(postedNativeNotifications.length, 1);
    expect(createdNativeCalendarEvents.length, 1);

    // 6. Tapping the Recall Watch button again removes the vehicle from Recall Watch
    final readyBtn =
        find.byKey(const ValueKey('toggle_recall_watch_$recallVin'));
    await tester.ensureVisible(readyBtn);
    await tester.pumpAndSettle();
    await tester.tap(readyBtn);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('recall_watch_badge_$recallVin')),
      findsNothing,
    );

    await tester.pump(const Duration(seconds: 1));
    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(notifChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(calendarChannel, null);
  });

  test(
      'Recall Watch triggers immediately if active recall already has a published fix and syncs conflict-free across Google Drive devices',
      () async {
    LocalScoutEngine.resetForTest();

    const vin = '1FM5K8DF0TGA55555';
    final explorerUnit = <String, dynamic>{
      'vin': vin,
      'stockNumber': 'F5555',
      'title': '2026 Ford Explorer ST-Line',
      'year': 2026,
      'make': 'Ford',
      'model': 'Explorer',
      'trim': 'ST-Line',
      'condition': 'New',
      'price': 48200.0,
      'location': 'Preston Ford of Denton',
      'drivetrain': '4WD',
    };

    final created = await LocalScoutEngine.createGuest(
      name: 'Devon Carter',
      phone: '(410) 555-0144',
      make: 'Ford',
      model: 'Explorer',
      mockCandidatesOverride: [explorerUnit],
    );
    await LocalScoutEngine.clearCalendarEvents();

    NhtsaRecallService.mockCheckHandler = (String queriedVin) async {
      return VinRecallCheckResult(
        id: 'chk-ready',
        vin: queriedVin,
        nhtsaUrl: 'https://www.nhtsa.gov/recalls?vin=$queriedVin',
        checkedAt: DateTime.now().toUtc().toIso8601String(),
        vehicleTitle: '2026 Ford Explorer ST-Line',
        vehicle: DecodedVinVehicle(
          vin: queriedVin,
          year: 2026,
          make: 'Ford',
          model: 'Explorer',
        ),
        hasRecalls: true,
        recallCount: 1,
        incompleteCount: 1,
        completeCount: 0,
        verdictHeadline: '1 Open Recall (Remedy Available)',
        geminiSummary: 'Remedy parts are available.',
        recommendedAction: 'Repair and call guest.',
        recalls: const [
          NhtsaRecallCampaign(
            campaignNumber: '25V901000',
            oemRecallNumber: '25S88',
            manufacturer: 'Ford Motor Company',
            component: 'REAR VIEW CAMERA',
            remedy: 'Dealers will replace the rear camera module free of charge.',
            completionStatus: 'incomplete',
            remedyAvailable: true,
          ),
        ],
      );
    };

    final res = await LocalScoutEngine.setMatchRecallWatch(
      guestId: created.guest.id,
      vin: vin,
      watch: true,
    );

    expect(res.fixTriggered, isTrue);
    expect(res.match.isOnRecallWatch, isTrue);
    expect(res.match.recallWatchStatus, 'fix_available');
    expect(
      MatchNotificationService.instance.notifications
          .any((n) => n.isRecallFixAlert && n.vin == vin),
      isTrue,
    );
    expect(
      CalendarService.instance.events.any(
        (e) =>
            e.guestId == created.guest.id &&
            e.title == 'Call Devon Carter — Recall Fix Available: Ford Explorer',
      ),
      isTrue,
    );

    // Multi-device cloud sync preserves Recall Watch LWW state across devices
    final deviceASnapshot = await LocalScoutEngine.exportCloudSnapshot();
    final staleDeviceBSnapshot = <String, dynamic>{
      'schemaVersion': 2,
      'guests': deviceASnapshot['guests'],
      'matches': [
        {
          ...res.match.toJson(),
          'isOnRecallWatch': false,
          'recallWatchAddedAt': null,
          'recallWatchUpdatedAt': null,
          'recallWatchStatus': '',
          'recallWatchSummary': '',
          'recallWatchFixNotifiedAt': null,
        },
      ],
    };

    final merged = LocalScoutEngine.simulateMultiDeviceCloudMergeForTest(
      deviceASnapshot: staleDeviceBSnapshot,
      deviceBSnapshot: deviceASnapshot,
    );
    final syncedMatches = (merged['matches'] as List<dynamic>)
        .where((m) => (m as Map)['guestId'] == created.guest.id)
        .toList();
    expect(syncedMatches.length, 1);
    final syncedMatch =
        VehicleMatch.fromJson(Map<String, dynamic>.from(syncedMatches.first as Map));
    expect(syncedMatch.isOnRecallWatch, isTrue);
    expect(syncedMatch.recallWatchStatus, 'fix_available');
    expect(syncedMatch.recallWatchFixNotifiedAt, isNotNull);

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
  });

  testWidgets(
      'Simple Inventory Search "Link to Guest" button lets user select an individual vehicle, see current monitored guests, and attach it as a Selected Candidate',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String? storedJson;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') {
          return storedJson ??
              jsonEncode({
                'guests': [],
                'matches': [],
                'settings': {'calendarPromptDismissed': true},
              });
        }
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['json'] is String) {
            storedJson = args['json'] as String;
          }
          return true;
        }
        return true;
      },
    );

    final broncoCandidate = <String, dynamic>{
      'vin': '3FMCR9B65SRE10001',
      'stockNumber': 'B10001',
      'title': '2025 Ford Bronco Sport Big Bend 4x4',
      'year': 2025,
      'make': 'Ford',
      'model': 'Bronco Sport',
      'trim': 'Big Bend',
      'condition': 'New',
      'price': 31990.0,
      'location': 'Preston Ford of Denton',
      'drivetrain': '4WD',
    };

    final rhonda = await LocalScoutEngine.createGuest(
      name: 'Rhonda Vanvorst',
      phone: '(302) 555-0148',
      make: 'Lincoln',
      model: 'Nautilus',
      mockCandidatesOverride: const [],
    );
    final devon = await LocalScoutEngine.createGuest(
      name: 'Devon Brooks',
      phone: '(410) 555-0192',
      make: 'Ford',
      model: 'Bronco Sport',
      mockCandidatesOverride: [broncoCandidate],
    );

    LocalScoutEngine.setMockPrestonCatalogForTest(<Map<String, dynamic>>[
      broncoCandidate,
      {
        'vin': '5FNYF8H55RB022222',
        'stockNumber': 'H22222',
        'title': '2024 Honda Passport EX-L AWD',
        'year': 2024,
        'make': 'Honda',
        'model': 'Passport',
        'trim': 'EX-L',
        'condition': 'Pre-Owned',
        'price': 33990.0,
        'mileage': 14200,
        'location': 'Preston Ford of Hurlock',
        'drivetrain': 'AWD',
        'transmission': 'Automatic',
      },
      {
        'vin': '5FNYF8H62SB033333',
        'stockNumber': 'H33333',
        'title': '2025 Honda Passport TrailSport AWD',
        'year': 2025,
        'make': 'Honda',
        'model': 'Passport',
        'trim': 'TrailSport',
        'condition': 'New',
        'price': 44850.0,
        'mileage': 12,
        'location': 'Preston Automotive Group',
        'drivetrain': 'AWD',
        'transmission': 'Automatic',
      },
    ]);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 2000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    int dataChangedCount = 0;
    String? openedGuestId;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InventorySearchScreen(
            onDataChanged: () => dataChangedCount++,
            onOpenGuestMatches: (gid) => openedGuestId = gid,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Search "honda passport" in Simple Inventory Search
    await tester.enterText(
      find.byKey(const ValueKey('inventory_natural_language_input')),
      'honda passport',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('inventory_search_submit_button')),
    );
    await tester.pumpAndSettle();

    // Verify section-level and per-card "Link to Guest" buttons are rendered
    final sectionLinkBtn =
        find.byKey(const ValueKey('inventory_section_link_to_guest_button'));
    final cardLinkBtnExl = find.byKey(
      const ValueKey('inventory_link_to_guest_button_5FNYF8H55RB022222'),
    );
    final cardLinkBtnTrailSport = find.byKey(
      const ValueKey('inventory_link_to_guest_button_5FNYF8H62SB033333'),
    );
    expect(sectionLinkBtn, findsOneWidget);
    expect(cardLinkBtnExl, findsOneWidget);
    expect(cardLinkBtnTrailSport, findsOneWidget);

    // 2. Tap section-level "Link to Guest" button -> shows vehicle selector + monitored guests list
    await tester.tap(sectionLinkBtn);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('link_vehicle_to_guest_dialog')),
      findsOneWidget,
    );
    expect(find.text('Current Monitored Guests (2)'), findsOneWidget);
    expect(
      find.byKey(ValueKey('link_guest_option_${rhonda.guest.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('link_guest_option_${devon.guest.id}')),
      findsOneWidget,
    );

    // Select the 2024 Honda Passport EX-L AWD individual vehicle inside the dialog
    await tester.tap(
      find.byKey(
        const ValueKey('link_dialog_vehicle_option_5FNYF8H55RB022222'),
      ),
    );
    await tester.pumpAndSettle();

    // Filter monitored guests by "Devon" and choose Devon Brooks
    await tester.enterText(
      find.byKey(const ValueKey('link_guest_search_input')),
      'Devon',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('link_guest_option_${rhonda.guest.id}')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(ValueKey('link_guest_option_${devon.guest.id}')),
    );
    await tester.pumpAndSettle();

    expect(dataChangedCount, 1);
    expect(
      find.byKey(const ValueKey('inventory_linked_badge_5FNYF8H55RB022222')),
      findsOneWidget,
    );
    expect(
      find.textContaining('Selected Candidate • Devon Brooks'),
      findsOneWidget,
    );

    // Tap "View Guest" in confirmation SnackBar
    expect(find.text('View Guest'), findsOneWidget);
    await tester.tap(find.text('View Guest'));
    await tester.pumpAndSettle();
    expect(openedGuestId, devon.guest.id);

    // 3. Also test per-card "Link to Guest" button on the 2025 TrailSport -> attach to Rhonda Vanvorst
    await tester.ensureVisible(cardLinkBtnTrailSport);
    await tester.pumpAndSettle();
    await tester.tap(cardLinkBtnTrailSport);
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(ValueKey('link_guest_option_${rhonda.guest.id}')),
    );
    await tester.pumpAndSettle();

    expect(dataChangedCount, 2);
    expect(
      find.byKey(const ValueKey('inventory_linked_badge_5FNYF8H62SB033333')),
      findsOneWidget,
    );

    // 4. Mount GuestMatchesScreen for Devon Brooks (monitoring Ford Bronco Sport)
    // and verify the linked 2024 Honda Passport EX-L AWD appears as a Selected Candidate!
    await tester.pumpWidget(
      MaterialApp(
        home: GuestMatchesScreen(
          key: UniqueKey(),
          guestId: devon.guest.id,
          onDataChanged: () {},
          onSelectMatch: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('2024 Honda Passport EX-L AWD'), findsOneWidget);
    expect(find.text('2025 Ford Bronco Sport Big Bend 4x4'), findsOneWidget);
    expect(find.text('SELECTED CANDIDATE'), findsOneWidget);
    expect(find.text('Marked Vehicles'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'Manually linked Selected Candidate vehicles persist across twice-daily scans, Google Drive cloud sync, and unselect cleanup',
      () async {
    LocalScoutEngine.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();

    final broncoUnit = <String, dynamic>{
      'vin': '1FMDE5BH0TLB44444',
      'stockNumber': 'FB4444',
      'title': '2026 Ford Bronco Big Bend 4WD',
      'year': 2026,
      'make': 'Ford',
      'model': 'Bronco',
      'trim': 'Big Bend',
      'condition': 'New',
      'price': 44200.0,
      'location': 'Preston Ford of Denton',
      'drivetrain': '4WD',
    };

    final created = await LocalScoutEngine.createGuest(
      name: 'Hannah Cole',
      phone: '(410) 555-0133',
      make: 'Ford',
      model: 'Bronco',
      mockCandidatesOverride: [broncoUnit],
    );

    LocalScoutEngine.setMockPrestonCatalogForTest(<Map<String, dynamic>>[
      broncoUnit,
      {
        'vin': '5FNYF8H55RB077777',
        'stockNumber': 'HP7777',
        'title': '2024 Honda Passport EX-L AWD',
        'year': 2024,
        'make': 'Honda',
        'model': 'Passport',
        'trim': 'EX-L',
        'condition': 'Pre-Owned',
        'price': 34500.0,
        'location': 'Preston Ford of Hurlock',
        'drivetrain': 'AWD',
      },
    ]);

    final lookup = await LocalScoutEngine.lookupInventoryByVinOrStock(
      query: '',
      naturalLanguageQuery: 'honda passport',
    );
    expect(lookup.vehicles.length, 1);
    final passportLookupVehicle = lookup.vehicles.single;
    expect(passportLookupVehicle.isThirdPartyCandidate, isFalse);

    // Attach Honda Passport to Hannah Cole (who monitors Ford Bronco)
    final linked = await LocalScoutEngine.linkInventoryVehicleToGuest(
      guestId: created.guest.id,
      vehicle: passportLookupVehicle,
    );
    expect(linked.match.isSelectedCandidate, isTrue);
    expect(linked.match.isManuallyLinked, isTrue);
    expect(linked.guest.selectedCandidateCount, 1);
    expect(linked.guest.matchCount, 2);

    // Run a scheduled 2:00 PM scan returning only the Ford Bronco criteria match:
    // the manually linked Honda Passport MUST be preserved as a Selected Candidate!
    final rescanned = await LocalScoutEngine.runSearchForSingleGuest(
      created.guest.id,
      slotLabel: '2:00 PM Daily Search',
      mockCandidatesOverride: [broncoUnit],
    );
    expect(rescanned.matches.length, 2);
    final passportAfterScan = rescanned.matches.firstWhere(
      (m) => m.vin == '5FNYF8H55RB077777',
    );
    expect(passportAfterScan.isSelectedCandidate, isTrue);
    expect(passportAfterScan.isManuallyLinked, isTrue);
    expect(rescanned.guest.selectedCandidateCount, 1);

    // Multi-device Google Drive sync preserves manually linked Selected Candidate
    // even when lastFullScanAt advanced during the 2:00 PM scan
    final deviceASnapshot = await LocalScoutEngine.exportCloudSnapshot();
    final deviceBEmptyMatchesSnapshot = <String, dynamic>{
      'schemaVersion': 2,
      'guests': deviceASnapshot['guests'],
      'matches': [
        rescanned.matches
            .firstWhere((m) => m.vin == '1FMDE5BH0TLB44444')
            .toJson(),
      ],
    };
    final merged = LocalScoutEngine.simulateMultiDeviceCloudMergeForTest(
      deviceASnapshot: deviceBEmptyMatchesSnapshot,
      deviceBSnapshot: deviceASnapshot,
    );
    final mergedVins = (merged['matches'] as List<dynamic>)
        .where((m) => (m as Map)['guestId'] == created.guest.id)
        .map((m) => (m as Map)['vin'].toString())
        .toSet();
    expect(mergedVins, containsAll(['1FMDE5BH0TLB44444', '5FNYF8H55RB077777']));

    // Re-apply snapshot and verify unmarking the non-criteria manually linked Passport removes it cleanly
    await LocalScoutEngine.mergeCloudSnapshot(deviceASnapshot);
    final afterUnselect = await LocalScoutEngine.setMatchSelectedCandidate(
      guestId: created.guest.id,
      vin: '5FNYF8H55RB077777',
      selected: false,
    );
    expect(afterUnselect.guest.selectedCandidateCount, 0);
    expect(
      afterUnselect.matches.map((m) => m.vin).toList(),
      equals(['1FMDE5BH0TLB44444']),
    );

    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
  });

  testWidgets(
      'Login options include Biometric (Fingerprint or Face) sign-in, enroll & sign in seamlessly, restore after sign-out, and re-authenticate from the expired login banner',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();
    BiometricAuthService.instance.resetForTest();

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    const authChannel = MethodChannel('com.prestonmotor.scout/google_auth');
    const bioChannel = MethodChannel('com.prestonmotor.scout/biometric_auth');

    String? storedJson;
    int biometricPromptCalls = 0;
    int interactivePickerCalls = 0;
    int silentSignInCalls = 0;
    String lastSilentEmailHint = '';

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') {
          return storedJson ??
              jsonEncode({
                'guests': [],
                'matches': [],
                'settings': {'calendarPromptDismissed': true},
              });
        }
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['json'] is String) {
            storedJson = args['json'] as String;
          }
          return true;
        }
        return true;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      bioChannel,
      (call) async {
        if (call.method == 'getBiometricStatus') {
          return <String, dynamic>{
            'available': true,
            'enrolled': true,
            'hasFingerprint': true,
            'hasFace': true,
            'status': 'ready',
          };
        }
        if (call.method == 'authenticateBiometric') {
          biometricPromptCalls++;
          return <String, dynamic>{
            'authenticated': true,
            'canceled': false,
            'status': 'authenticated',
          };
        }
        return true;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      authChannel,
      (call) async {
        if (call.method == 'getSigningInfo') {
          return <String, dynamic>{
            'packageName': 'com.prestonmotor.preston_guest_scout',
            'sha1': OAuthDefaults.kConfiguredAndroidSigningSha1,
            'savedEmail': '',
          };
        }
        if (call.method == 'signInWithGoogle') {
          interactivePickerCalls++;
          return <String, dynamic>{
            'signedIn': true,
            'email': 'sending2obi@gmail.com',
            'displayName': 'Obi Onyeador',
            'photoUrl': '',
            'accessToken': 'ya29.mock_first_token',
            'authMethod': 'native_google_sso',
          };
        }
        if (call.method == 'silentSignIn') {
          silentSignInCalls++;
          final args = (call.arguments as Map?) ?? const {};
          lastSilentEmailHint = args['emailHint']?.toString() ?? '';
          if (lastSilentEmailHint.isNotEmpty) {
            return <String, dynamic>{
              'signedIn': true,
              'email': lastSilentEmailHint,
              'displayName': 'Obi Onyeador',
              'photoUrl': '',
              'accessToken': 'ya29.mock_biometric_restored_token',
              'authMethod': 'native_google_sso',
            };
          }
          return <String, dynamic>{'signedIn': false};
        }
        if (call.method == 'signOut') {
          return true;
        }
        return null;
      },
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await GoogleDriveSyncService.instance.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GoogleAccountSyncDialog(onSynced: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Login Options display Biometric (Fingerprint or Face) sign-in alongside Google SSO
    expect(find.text('Sign in with Google or Biometrics'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('biometric_login_option_badge')),
      findsOneWidget,
    );
    expect(
      find.textContaining('Biometric Login ready (Fingerprint or Face)'),
      findsOneWidget,
    );
    final bioSignInBtn = find.byKey(const ValueKey('biometric_sign_in_button'));
    expect(bioSignInBtn, findsOneWidget);
    expect(find.text('Sign in with Biometrics'), findsOneWidget);

    // 2. First-time tap on "Sign in with Biometrics" prompts Fingerprint/Face, chains into Google SSO, and auto-enrolls Biometric Login
    await tester.tap(bioSignInBtn);
    await tester.pumpAndSettle();

    expect(biometricPromptCalls, 1);
    expect(interactivePickerCalls, 1);
    expect(GoogleDriveSyncService.instance.isSignedIn, isTrue);
    expect(GoogleDriveSyncService.instance.authMethod, 'biometric_sso');
    expect(BiometricAuthService.instance.isBiometricLoginEnabled, isTrue);
    expect(
      BiometricAuthService.instance.enrolledEmail,
      'sending2obi@gmail.com',
    );
    expect(
      find.text('Biometric Login (Fingerprint / Face)'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('biometric_settings_card')),
      findsOneWidget,
    );

    // 3. Sign out -> Biometric enrollment remains ready for sending2obi@gmail.com,
    // and tapping "Sign in with Biometrics" signs right back in via silentSignIn(emailHint) without re-opening picker!
    await tester.tap(find.text('Sign Out'));
    await tester.pumpAndSettle();

    expect(GoogleDriveSyncService.instance.isSignedIn, isFalse);
    expect(
      find.textContaining(
        'Biometric Login (Fingerprint or Face) ready for sending2obi@gmail.com',
      ),
      findsOneWidget,
    );

    final prevSilentCalls = silentSignInCalls;
    await tester.tap(find.byKey(const ValueKey('biometric_sign_in_button')));
    await tester.pumpAndSettle();

    expect(biometricPromptCalls, 2);
    expect(interactivePickerCalls, 1); // Did NOT need interactive picker again!
    expect(silentSignInCalls, greaterThan(prevSilentCalls));
    expect(lastSilentEmailHint, 'sending2obi@gmail.com');
    expect(GoogleDriveSyncService.instance.isSignedIn, isTrue);

    // 4. Mark session expired and mount MainShellScreen -> Expired Login Banner exposes 1-tap "Biometric Login"
    await GoogleDriveSyncService.instance.markSessionExpired();
    await tester.pumpWidget(
      MaterialApp(
        home: MainShellScreen(
          themeMode: ThemeMode.light,
          onToggleTheme: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('login_expired_banner')), findsOneWidget);
    final bannerBioBtn =
        find.byKey(const ValueKey('login_expired_banner_biometric_button'));
    expect(bannerBioBtn, findsOneWidget);
    expect(find.text('Biometric Login'), findsOneWidget);

    await tester.tap(bannerBioBtn);
    await tester.pumpAndSettle();

    expect(biometricPromptCalls, 3);
    expect(GoogleDriveSyncService.instance.isSignedIn, isTrue);
    expect(GoogleDriveSyncService.instance.isSessionExpired, isFalse);
    expect(find.byKey(const ValueKey('login_expired_banner')), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    GoogleDriveSyncService.instance.resetForTest();
    BiometricAuthService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(authChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(bioChannel, null);
  });

  testWidgets(
      'BiometricAuthService handles Face-only / Fingerprint-only labels, unenrolled device settings prompt, and optional Require Biometric Unlock on App Open',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();
    BiometricAuthService.instance.resetForTest();

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    const authChannel = MethodChannel('com.prestonmotor.scout/google_auth');
    const bioChannel = MethodChannel('com.prestonmotor.scout/biometric_auth');

    String? storedJson;
    bool openedEnrollSettings = false;

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') {
          return storedJson ??
              jsonEncode({
                'guests': [],
                'matches': [],
                'settings': {'calendarPromptDismissed': true},
              });
        }
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['json'] is String) {
            storedJson = args['json'] as String;
          }
          return true;
        }
        return true;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      authChannel,
      (call) async {
        if (call.method == 'getSigningInfo') {
          return <String, dynamic>{
            'packageName': 'com.prestonmotor.preston_guest_scout',
            'sha1': OAuthDefaults.kConfiguredAndroidSigningSha1,
            'savedEmail': '',
          };
        }
        if (call.method == 'silentSignIn') {
          return <String, dynamic>{'signedIn': false};
        }
        return null;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      bioChannel,
      (call) async {
        if (call.method == 'openBiometricEnrollSettings') {
          openedEnrollSettings = true;
          return true;
        }
        return null;
      },
    );

    // 1. Face-only & Fingerprint-only labels
    BiometricAuthService.instance.configureMockBiometricsForTest(
      available: true,
      enrolled: true,
      hasFingerprint: false,
      hasFace: true,
    );
    expect(BiometricAuthService.instance.biometricTypeLabel, 'Face Authentication');

    BiometricAuthService.instance.configureMockBiometricsForTest(
      available: true,
      enrolled: true,
      hasFingerprint: true,
      hasFace: false,
    );
    expect(BiometricAuthService.instance.biometricTypeLabel, 'Fingerprint');

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // 2. Hardware present but unenrolled -> button offers "Set Up Fingerprint / Face" and launches OS Biometric Settings
    BiometricAuthService.instance.configureMockBiometricsForTest(
      available: true,
      enrolled: false,
      hasFingerprint: true,
      hasFace: true,
      status: 'none_enrolled',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GoogleAccountSyncDialog(onSynced: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Set Up Fingerprint / Face'), findsOneWidget);
    final enrollBtn = find.byKey(const ValueKey('biometric_sign_in_button'));
    await tester.ensureVisible(enrollBtn);
    await tester.tap(enrollBtn);
    await tester.pumpAndSettle();
    expect(openedEnrollSettings, isTrue);

    // 3. Optional Require Biometric Unlock on App Open locks workspace until unlocked via Fingerprint or Face
    BiometricAuthService.instance.configureMockBiometricsForTest(
      available: true,
      enrolled: true,
      hasFingerprint: true,
      hasFace: true,
      authHandler: ({required title, required subtitle}) async =>
          const BiometricAuthOutcome(
        authenticated: true,
        status: 'authenticated',
      ),
    );
    await BiometricAuthService.instance.enableBiometricLoginForAccount(
      email: 'sending2obi@gmail.com',
      displayName: 'Obi Onyeador',
    );
    final lockEnabled =
        await BiometricAuthService.instance.setRequireBiometricOnAppOpen(true);
    expect(lockEnabled, isTrue);

    // Simulate cold start with persisted biometric app-lock preference
    BiometricAuthService.instance.resetForTest();
    BiometricAuthService.instance.configureMockBiometricsForTest(
      available: true,
      enrolled: true,
      hasFingerprint: true,
      hasFace: true,
      authHandler: ({required title, required subtitle}) async =>
          const BiometricAuthOutcome(
        authenticated: true,
        status: 'authenticated',
      ),
    );
    await BiometricAuthService.instance.initialize();
    expect(BiometricAuthService.instance.isAppLocked, isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: MainShellScreen(
          themeMode: ThemeMode.light,
          onToggleTheme: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('biometric_app_lock_overlay')),
      findsOneWidget,
    );
    expect(find.text('Biometric Authentication Required'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('biometric_unlock_app_button')));
    await tester.pumpAndSettle();

    expect(BiometricAuthService.instance.isAppLocked, isFalse);
    expect(
      find.byKey(const ValueKey('biometric_app_lock_overlay')),
      findsNothing,
    );

    await tester.pump(const Duration(seconds: 1));
    GoogleDriveSyncService.instance.resetForTest();
    BiometricAuthService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(authChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(bioChannel, null);
  });

  testWidgets(
      'Signing in once keeps the user permanently signed in across multi-day token expiry, offline startups, and silent renewal until explicit Sign Out',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();
    BiometricAuthService.instance.resetForTest();
    LocalScoutEngine.setMockWebsiteVinsVerifierForTest((_) async => null);

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    const authChannel = MethodChannel('com.prestonmotor.scout/google_auth');

    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {
        'calendarPromptDismissed': true,
      },
    });

    bool isDeviceOnline = true;
    final List<String> silentEmailHintsReceived = <String>[];

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      authChannel,
      (call) async {
        if (call.method == 'getSigningInfo') {
          return <String, dynamic>{
            'packageName': 'com.prestonmotor.preston_guest_scout',
            'sha1': OAuthDefaults.kConfiguredAndroidSigningSha1,
            'savedEmail': '',
          };
        }
        if (call.method == 'signInWithGoogle') {
          return <String, dynamic>{
            'signedIn': true,
            'email': 'obi@prestonmotor.com',
            'displayName': 'Obi Onyeador',
            'accessToken': 'initial-1hr-token',
            'expiresAtMs': DateTime.now()
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'authMethod': 'web_gis_sso',
          };
        }
        if (call.method == 'silentSignIn') {
          final args = call.arguments as Map?;
          final hint = args?['emailHint']?.toString() ?? '';
          if (hint.isNotEmpty) silentEmailHintsReceived.add(hint);
          if (!isDeviceOnline) {
            return <String, dynamic>{
              'signedIn': false,
              'transientError': true,
              'selectedEmail': hint,
            };
          }
          if (hint == 'obi@prestonmotor.com') {
            return <String, dynamic>{
              'signedIn': true,
              'email': 'obi@prestonmotor.com',
              'displayName': 'Obi Onyeador',
              'accessToken': 'fresh-silent-token-day3',
              'expiresAtMs': DateTime.now()
                  .add(const Duration(hours: 1))
                  .millisecondsSinceEpoch,
              'authMethod': 'native_google_sso',
            };
          }
          return <String, dynamic>{'signedIn': false};
        }
        if (call.method == 'signOut') {
          return true;
        }
        return null;
      },
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1360, 1100);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // 1. User signs in once
    final signedInOk = await GoogleDriveSyncService.instance.signInWithGoogle();
    expect(signedInOk, isTrue);
    expect(GoogleDriveSyncService.instance.isSignedIn, isTrue);
    expect(GoogleDriveSyncService.instance.keepSignedInPermanently, isTrue);
    expect(GoogleDriveSyncService.instance.isSessionExpired, isFalse);

    // Open GoogleAccountSyncDialog and verify "Stays Signed In Permanently" badge is shown
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GoogleAccountSyncDialog(onSynced: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('permanent_sign_in_badge')),
      findsOneWidget,
    );
    expect(find.text('Stays Signed In Permanently'), findsOneWidget);

    // 2. Simulate closing the app and reopening 3 days later WHILE OFFLINE
    //    (initial 1-hour accessToken expired 71 hours ago)
    final storeDecoded =
        Map<String, dynamic>.from(jsonDecode(persistedStore) as Map);
    final settingsMap =
        Map<String, dynamic>.from(storeDecoded['settings'] as Map);
    final savedSession =
        Map<String, dynamic>.from(settingsMap['googleAuthSession'] as Map);
    expect(savedSession['keepSignedInPermanently'], isTrue);
    savedSession['expiresAtMs'] = DateTime.now()
        .subtract(const Duration(hours: 71))
        .millisecondsSinceEpoch;
    settingsMap['googleAuthSession'] = savedSession;
    storeDecoded['settings'] = settingsMap;
    persistedStore = jsonEncode(storeDecoded);

    isDeviceOnline = false;
    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.resetForTest();

    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    // Even offline 3 days after the 1-hour token window, the user STAYS permanently signed in
    // with zero "Your login has expired" banner!
    expect(GoogleDriveSyncService.instance.isSignedIn, isTrue);
    expect(GoogleDriveSyncService.instance.keepSignedInPermanently, isTrue);
    expect(GoogleDriveSyncService.instance.isSessionExpired, isFalse);
    expect(GoogleDriveSyncService.instance.userEmail, 'obi@prestonmotor.com');
    expect(find.byKey(const ValueKey('login_expired_banner')), findsNothing);
    expect(find.text('Obi • Drive Synced'), findsOneWidget);

    // 3. Device comes back online -> checkSessionExpiry silently renews token using emailHint
    isDeviceOnline = true;
    await GoogleDriveSyncService.instance.checkSessionExpiry();
    await tester.pumpAndSettle();

    expect(silentEmailHintsReceived, contains('obi@prestonmotor.com'));
    expect(GoogleDriveSyncService.instance.isSignedIn, isTrue);
    expect(GoogleDriveSyncService.instance.isSessionExpired, isFalse);
    expect(
      GoogleDriveSyncService.instance.accessToken,
      'fresh-silent-token-day3',
    );

    // 4. Verify OAuth 2.0 refresh_token permanent renewal also works for biometric_sso / oauth_pkce 5 days later
    final fiveDaysAgoMs = DateTime.now()
        .subtract(const Duration(days: 5))
        .millisecondsSinceEpoch;
    persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {
        'calendarPromptDismissed': true,
        'googleAuthSession': {
          'signedIn': true,
          'keepSignedInPermanently': true,
          'email': 'obi@prestonmotor.com',
          'displayName': 'Obi Onyeador',
          'accessToken': 'stale-5day-token',
          'refreshToken': 'perm-refresh-tok-777',
          'expiresAtMs': fiveDaysAgoMs,
          'authMethod': 'biometric_sso',
        },
      },
    });

    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.resetForTest();
    int oauthRefreshCalls = 0;
    GoogleDriveSyncService.instance.setMockTokenRefreshHandlerForTest(
      ({required refreshToken, required clientId}) async {
        oauthRefreshCalls++;
        expect(refreshToken, 'perm-refresh-tok-777');
        return <String, dynamic>{
          'access_token': 'refreshed-oauth-token-day5',
          'expires_in': 3600,
        };
      },
    );

    await GoogleDriveSyncService.instance.initialize();
    expect(oauthRefreshCalls, 1);
    expect(GoogleDriveSyncService.instance.isSignedIn, isTrue);
    expect(GoogleDriveSyncService.instance.keepSignedInPermanently, isTrue);
    expect(GoogleDriveSyncService.instance.authMethod, 'biometric_sso');
    expect(
      GoogleDriveSyncService.instance.accessToken,
      'refreshed-oauth-token-day5',
    );

    // 5. Explicit Sign Out is the ONLY action that signs the user out and clears permanent sign-in
    await GoogleDriveSyncService.instance.signOut();
    await tester.pumpAndSettle();
    expect(GoogleDriveSyncService.instance.isSignedIn, isFalse);
    expect(GoogleDriveSyncService.instance.keepSignedInPermanently, isFalse);
    expect(GoogleDriveSyncService.instance.isSessionExpired, isFalse);

    // Cold restart after explicit Sign Out stays signed out
    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.resetForTest();
    await GoogleDriveSyncService.instance.initialize();
    expect(GoogleDriveSyncService.instance.isSignedIn, isFalse);
    expect(GoogleDriveSyncService.instance.keepSignedInPermanently, isFalse);

    await tester.pump(const Duration(seconds: 1));
    GoogleDriveSyncService.instance.resetForTest();
    BiometricAuthService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(authChannel, null);
  });

  testWidgets(
      'Quick Guest & Vehicle Search supports searching and choosing a specific VIN or Stock # to associate with the guest in addition to the general search',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    final mockCatalog = <Map<String, dynamic>>[
      {
        'vin': '1FTFW1E87RFA10011',
        'stockNumber': 'F260111',
        'title': '2026 Ford F-150 XLT',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 51200.0,
        'location': 'Preston Ford of Hurlock',
        'drivetrain': '4WD',
        'exteriorColor': 'Oxford White',
      },
      {
        'vin': '1FTFW1E87RFA10012',
        'stockNumber': 'F260112',
        'title': '2026 Ford F-150 XLT',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 53900.0,
        'location': 'Boulevard Ford of Georgetown',
        'drivetrain': '4WD',
        'exteriorColor': 'Carbonized Gray',
      },
      {
        'vin': '5LMPJ8KA0RJA99999',
        'stockNumber': 'L240901',
        'title': '2024 Lincoln Nautilus Reserve',
        'year': 2024,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Reserve',
        'condition': 'Pre-Owned',
        'price': 44500.0,
        'location': 'Preston Lincoln of Hurlock',
        'drivetrain': 'AWD',
        'exteriorColor': 'Infinite Black',
      },
      {
        'vin': '1FMUK8DH8RGA99999',
        'stockNumber': 'F240902',
        'title': '2024 Ford Explorer XLT',
        'year': 2024,
        'make': 'Ford',
        'model': 'Explorer',
        'trim': 'XLT',
        'condition': 'Pre-Owned',
        'price': 36900.0,
        'location': 'Pittsville Ford',
        'drivetrain': '4WD',
        'exteriorColor': 'Iconic Silver',
      },
    ];

    LocalScoutEngine.setMockPrestonCatalogForTest(mockCatalog);
    LocalScoutEngine.setMockWebsiteVinsVerifierForTest((vins) async => null);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1360, 1200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    // 1. Verify Specific VIN or Stock # field & Find Vehicle button render on Quick Guest & Vehicle Search
    expect(
      find.byKey(const ValueKey('intake_specific_vin_stock_section')),
      findsOneWidget,
    );
    final specificField =
        find.byKey(const ValueKey('intake_specific_vin_stock_field'));
    final lookupBtn =
        find.byKey(const ValueKey('intake_lookup_vin_stock_button'));
    expect(specificField, findsOneWidget);
    expect(lookupBtn, findsOneWidget);

    // 2. Fill out Guest Name + General Search (Ford F-150 under $55,000)
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Guest Full Name *'),
      'Jordan Mercer',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Make'),
      'Ford',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Model'),
      'F-150',
    );
    await tester.enterText(
      find.byKey(const ValueKey('intake_max_price_field')),
      '55000',
    );
    await tester.pumpAndSettle();

    // 3. Search a partial 6-character VIN suffix ("A99999") matching 2 vehicles so user can choose one
    await tester.enterText(specificField, 'A99999');
    await tester.pumpAndSettle();
    await tester.ensureVisible(lookupBtn);
    await tester.tap(lookupBtn);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('intake_vin_stock_results_list')),
      findsOneWidget,
    );
    expect(find.text('2024 Lincoln Nautilus Reserve'), findsOneWidget);
    expect(find.text('2024 Ford Explorer XLT'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('intake_associated_vehicles_bar')),
      findsNothing,
    );

    // 4. Attempting to submit before choosing among the 2 partial matches prompts user to choose
    final saveBtn = find.text('Save Guest & Start Twice-Daily Search');
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();
    expect(await LocalScoutEngine.getAllGuests(), isEmpty);

    // 5. Choose ONLY the 2024 Lincoln Nautilus Reserve (Stock #L240901) to associate with Jordan Mercer
    final chooseNautilusBtn = find.byKey(
      const ValueKey('intake_choose_vehicle_5LMPJ8KA0RJA99999'),
    );
    await tester.ensureVisible(chooseNautilusBtn);
    await tester.tap(chooseNautilusBtn);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('intake_associated_vehicles_bar')),
      findsOneWidget,
    );
    expect(find.text('Chosen for Guest'), findsOneWidget);
    expect(
      find.textContaining('Associated Vehicle: Stock #L240901'),
      findsOneWidget,
    );

    // 6. Save Guest & Start Twice-Daily Search -> saves BOTH General Search matches AND chosen specific vehicle!
    ScaffoldMessenger.of(tester.element(saveBtn)).clearSnackBars();
    await tester.pumpAndSettle();
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    final guests = await LocalScoutEngine.getAllGuests();
    expect(guests.length, 1);
    final jordan = guests.first;
    expect(jordan.name, 'Jordan Mercer');
    expect(jordan.effectiveTargets.length, 2);
    expect(jordan.effectiveTargets[0].make, 'Ford');
    expect(jordan.effectiveTargets[0].model, 'F-150');
    expect(jordan.effectiveTargets[1].specificVinOrStock, 'L240901');
    expect(jordan.targetVehicleLabel, contains('Stock #L240901'));

    final details = await LocalScoutEngine.getGuestWithMatches(jordan.id);
    final matchedVins = details.matches.map((m) => m.vin).toSet();
    // Both general F-150 matches + chosen Lincoln Nautilus Reserve are present (Explorer is excluded!)
    expect(details.matches.length, 3);
    expect(
      matchedVins,
      containsAll([
        '1FTFW1E87RFA10011',
        '1FTFW1E87RFA10012',
        '5LMPJ8KA0RJA99999',
      ]),
    );
    expect(matchedVins, isNot(contains('1FMUK8DH8RGA99999')));

    final associatedMatch = details.matches
        .firstWhere((m) => m.vin == '5LMPJ8KA0RJA99999');
    expect(associatedMatch.isSelectedCandidate, isTrue);
    expect(associatedMatch.isManuallyLinked, isTrue);
    expect(jordan.selectedCandidateCount, 1);

    // 7. Narrowing the general F-150 maxPrice to $52,000 removes the $53,900 F-150
    //    while preserving the associated Lincoln Nautilus Reserve Selected Candidate!
    final updated = await LocalScoutEngine.updateVehicleTargetOnGuest(
      guestId: jordan.id,
      targetId: jordan.effectiveTargets.first.id,
      make: 'Ford',
      model: 'F-150',
      maxPrice: 52000,
      mockCandidatesOverride: mockCatalog,
    );
    final updatedVins = updated.matches.map((m) => m.vin).toSet();
    expect(updated.matches.length, 2);
    expect(
      updatedVins,
      containsAll(['1FTFW1E87RFA10011', '5LMPJ8KA0RJA99999']),
    );
    expect(updatedVins, isNot(contains('1FTFW1E87RFA10012')));

    await tester.pump(const Duration(seconds: 1));
    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'Specific VIN or Stock # standalone & incoming-unit monitoring matches only the exact VIN/Stock when it arrives on prestonmotor.com',
      () async {
    LocalScoutEngine.resetForTest();
    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, (call) async {
      if (call.method == 'readLocalStore') return persistedStore;
      if (call.method == 'writeLocalStore') {
        final args = call.arguments as Map?;
        if (args != null && args['storeJson'] is String) {
          persistedStore = args['storeJson'] as String;
        }
        return true;
      }
      return true;
    });

    final initialLot = <Map<String, dynamic>>[
      {
        'vin': '1FTFW1E87RFA10011',
        'stockNumber': 'F260111',
        'title': '2026 Ford F-150 XLT',
        'year': 2026,
        'make': 'Ford',
        'model': 'F-150',
        'trim': 'XLT',
        'condition': 'New',
        'price': 51200.0,
        'location': 'Preston Ford of Hurlock',
      },
    ];

    // 1. Save guest with ONLY Guest Name + incoming factory-order Stock #ORDER27X (not yet on lot)
    final created = await LocalScoutEngine.createGuest(
      name: 'Casey Dalton',
      specificVinOrStock: 'Stock #ORDER27X',
      mockCandidatesOverride: initialLot,
    );
    expect(created.guest.effectiveTargets.length, 1);
    expect(created.guest.effectiveTargets.first.specificVinOrStock, 'ORDER27X');
    expect(created.guest.targetVehicleLabel, 'Stock #ORDER27X');
    // Must NOT match random unfiltered lot trucks!
    expect(created.matchesFound, 0);

    // 2. Incoming Stock #ORDER27X arrives on prestonmotor.com during next twice-daily scan
    final updatedLot = <Map<String, dynamic>>[
      ...initialLot,
      {
        'vin': '1FMDE5BH9RLA77777',
        'stockNumber': 'ORDER27X',
        'title': '2026 Ford Bronco Outer Banks',
        'year': 2026,
        'make': 'Ford',
        'model': 'Bronco',
        'trim': 'Outer Banks',
        'condition': 'New',
        'price': 54400.0,
        'location': 'Preston Ford of Hurlock',
      },
    ];
    LocalScoutEngine.setMockPrestonCatalogForTest(updatedLot);

    final scanRes = await LocalScoutEngine.runSearchForSingleGuest(
      created.guest.id,
      slotLabel: '7:30 AM Daily Scan',
      isInitialSearch: false,
    );
    expect(scanRes.matches.length, 1);
    expect(scanRes.guest.matchCount, 1);

    final details = await LocalScoutEngine.getGuestWithMatches(created.guest.id);
    expect(details.matches.length, 1);
    expect(details.matches.first.vin, '1FMDE5BH9RLA77777');
    expect(details.matches.first.stockNumber, 'ORDER27X');

    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'AutoCheckService validates VINs and Dealership Stock Numbers, sanitizes standalone HTML, and parses Experian AutoCheck scores, owners, checks, and history events',
      () {
    // 1. 17-character VIN validation & embedded VIN extraction
    final vinCheck =
        AutoCheckService.validateAndNormalizeInput('1FTER4LR0SLE06844');
    expect(vinCheck.valid, isTrue);
    expect(vinCheck.cleanQuery, '1FTER4LR0SLE06844');
    expect(vinCheck.queryType, 'vin');

    final embeddedCheck = AutoCheckService.validateAndNormalizeInput(
      'https://www.prestonmotor.com/used-Lewes-2025-Ford-Ranger-1FTER4LR0SLE06844',
    );
    expect(embeddedCheck.valid, isTrue);
    expect(embeddedCheck.cleanQuery, '1FTER4LR0SLE06844');
    expect(embeddedCheck.queryType, 'vin');

    // Rejects invalid 17-character VINs containing I, O, or Q
    final invalidVin =
        AutoCheckService.validateAndNormalizeInput('1FTER4LR0SLE0684I');
    expect(invalidVin.valid, isFalse);
    expect(invalidVin.error, contains('I, O, or Q'));

    // 2. Dealership Stock Number validation (including Stock # / # prefixes and stock codes containing O/I/Q)
    final stockCheck =
        AutoCheckService.validateAndNormalizeInput('Stock #LZ681B');
    expect(stockCheck.valid, isTrue);
    expect(stockCheck.cleanQuery, 'LZ681B');
    expect(stockCheck.cleanAlnum, 'LZ681B');
    expect(stockCheck.queryType, 'stock');

    final stockWithQ = AutoCheckService.validateAndNormalizeInput('#F2601Q4');
    expect(stockWithQ.valid, isTrue);
    expect(stockWithQ.cleanQuery, 'F2601Q4');
    expect(stockWithQ.queryType, 'stock');

    // 3. Standalone downloadable HTML injection & Experian AutoCheck HTML parsing
    const sampleIpacketAutoCheckHtml = '''
<!DOCTYPE html>
<html lang="en">
<head><script src="/ip-anti-bot-relative-script" async></script></head>
<body>
  <div>Welcome to AutoCheck - Full Report</div>
  <div>Experian AutoCheck Report Report run: 12/17/2026 23:54:27 EST</div>
  <div>2025 Ford Ranger Raptor Crew Cab 4D (3.0L V6 DI Gasoline) VIN: 1FTER4LR0SLE06844</div>
  <div>Class: Pickup - Midsize Country of Assembly: United States Vehicle Age: 1 year(s) Estimated In Service: 05/15/2025 Last Reported Odometer: 19,760 (09/03/2026)</div>
  <div>Vehicle Usage Personal AutoCheck Score 94 91 96 AutoCheck Score Similar vehicles usually range between 91 and 96</div>
  <div>This vehicle has a 94% likelihood that it will be on the road in 5 years.</div>
  <div>Vehicle History at a Glance
    State Title Brand Clean
    Auction Brand / Issues No Issue
    Accident / Damage No Accidents or Damage Reported No Issue
    Open Recall Check No Open Recalls
    Insurance Loss / Transfer No Issue
    Odometer Check Last reported odometer: 19,760 (09/03/2026) No Issue
    Certified Pre-Owned No CPO Info Available
    Service / Repair 13 Service Record(s) Reported VIEW SERVICE HISTORY --> No Issue
    Additional History No Issues Reported -->
    This vehicle is eligible for Buyback Protection
  </div>
  <div>2025 Owner 1 Location: MD Owned From: 05/2025 Usage: Personal Event Date Location Odometer Data Source Details</div>
  <table>
    <tr><td>05/15/2025</td><td>STATESVILLE, NC</td><td>3,355</td><td>Motor Vehicle Dept.</td><td>Title Registration Event/Renewal</td></tr>
    <tr><td>09/04/2025</td><td>PITTSVILLE, MD</td><td>7,640</td><td>Pittsville Ford</td><td>Lube, Oil And/Or Filter Changed</td></tr>
  </table>
</body>
</html>
''';

    final standalone = AutoCheckService.prepareStandaloneAutoCheckHtml(
      sampleIpacketAutoCheckHtml,
      vehicleTitle: '2025 Ford Ranger Raptor',
      vin: '1FTER4LR0SLE06844',
    );
    expect(standalone, contains('<base href="https://www.autocheck.com/">'));
    expect(standalone, isNot(contains('/ip-anti-bot-relative-script')));
    expect(
      standalone,
      contains('AutoCheck History Report - 2025 Ford Ranger Raptor'),
    );

    final parsed =
        AutoCheckService.parseAutoCheckReportHtml(sampleIpacketAutoCheckHtml);
    expect(parsed.extractedVin, '1FTER4LR0SLE06844');
    expect(parsed.reportRunAt, '12/17/2026 23:54:27 EST');
    expect(parsed.vehicleClass, 'Pickup - Midsize');
    expect(parsed.countryOfAssembly, 'United States');
    expect(parsed.estimatedInService, '05/15/2025');
    expect(parsed.lastReportedOdometer, '19,760 (09/03/2026)');
    expect(parsed.vehicleUsage, 'Personal');
    expect(parsed.autoCheckScore, 94);
    expect(parsed.similarScoreMin, 91);
    expect(parsed.similarScoreMax, 96);
    expect(parsed.fiveYearOutlookPercent, 94);
    expect(parsed.buybackProtectionEligible, isTrue);
    expect(parsed.ownerCount, 1);
    expect(parsed.titleBrandStatus, 'Clean');
    expect(parsed.accidentDamageStatus, 'No Accidents or Damage Reported');
    expect(parsed.openRecallStatus, 'No Open Recalls');
    expect(parsed.serviceRecordsSummary, '13 Service Record(s) Reported');
    expect(parsed.atAGlanceChecks.length, greaterThanOrEqualTo(7));
    expect(parsed.historyEvents.length, 2);
    expect(parsed.historyEvents.first.eventDate, '05/15/2025');
    expect(parsed.historyEvents.first.odometer, '3,355');
  });

  testWidgets(
      'MainShellScreen exposes Page 6 (AutoCheck Report) and AutoCheckScreen pulls report via Auto iPacket by Stock # or VIN and downloads it',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    const docChannel = MethodChannel('com.prestonmotor.scout/window_sticker');

    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    final savedDownloads = <Map<String, dynamic>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      docChannel,
      (call) async {
        if (call.method == 'convertHtmlToPdf') {
          // Simulate native Android WebView -> PdfDocument multi-page PDF bytes
          return Uint8List.fromList(utf8.encode('%PDF-1.4-mock-autocheck-pdf'));
        }
        if (call.method == 'renderPdfPages') {
          return <Uint8List>[];
        }
        if (call.method == 'saveFileToDownloads') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final fileName = args['fileName']?.toString() ?? 'AutoCheck.pdf';
          savedDownloads.add(args);
          return <String, dynamic>{
            'ok': true,
            'displayPath': 'Downloads/$fileName',
            'uri': 'content://media/external/downloads/901',
          };
        }
        return null;
      },
    );

    final pulledQueries = <String>[];
    AutoCheckService.mockPullHandler = (query) async {
      pulledQueries.add(query);
      return const AutoCheckReportResult(
        vin: '1FTER4LR0SLE06844',
        stockNumber: 'LZ681B',
        queryUsed: 'LZ681B',
        queryType: 'stock',
        vehicleId: 2168494108,
        year: 2025,
        make: 'Ford',
        model: 'Ranger',
        trim: 'Raptor',
        vehicleTitle: '2025 Ford Ranger Raptor',
        storeName: 'Boulevard Ford Lincoln',
        condition: 'Pre-Owned',
        price: 56990.0,
        mileage: 19760,
        lastReportedOdometer: '19,760 (09/03/2026)',
        vehicleUsage: 'Personal',
        autoCheckScore: 94,
        similarScoreMin: 91,
        similarScoreMax: 96,
        fiveYearOutlookPercent: 94,
        buybackProtectionEligible: true,
        ownerCount: 1,
        titleBrandStatus: 'Clean',
        accidentDamageStatus: 'No Accidents or Damage Reported',
        openRecallStatus: 'No Open Recalls',
        serviceRecordsSummary: '13 Service Record(s) Reported',
        atAGlanceChecks: [
          AutoCheckGlanceItem(
            category: 'State Title Brand',
            status: 'Clean',
            passed: true,
          ),
          AutoCheckGlanceItem(
            category: 'Accident / Damage',
            status: 'No Accidents or Damage Reported',
            passed: true,
          ),
        ],
        historyEvents: [
          AutoCheckHistoryEvent(
            eventDate: '09/04/2025',
            location: 'PITTSVILLE, MD',
            odometer: '7,640',
            dataSource: 'Pittsville Ford',
            details: 'Multiple Point Vehicle Inspection',
          ),
        ],
        salesSummary:
            '1-Owner 2025 Ford Ranger Raptor with a 94/100 AutoCheck Score, Clean Title, zero accidents, and Buyback Protection eligibility.',
        reportUrl: 'https://djapi.autoipacket.com/v3/fetch_autocheck/mock-jwt',
        fileName: 'AutoCheck-1FTER4LR0SLE06844.html',
        reportHtml:
            '<!DOCTYPE html><html><head><title>AutoCheck</title></head><body><h1>2025 Ford Ranger Raptor</h1></body></html>',
        reportSizeBytes: 120,
      );
    };

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1360, 1100);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    // 1. Verify Page 6 ("AutoCheck Report") appears in NavigationRail and opens AutoCheckScreen
    final navAutoCheck = find.text('AutoCheck Report');
    expect(navAutoCheck, findsOneWidget);
    await tester.tap(navAutoCheck);
    await tester.pumpAndSettle();

    expect(find.byType(AutoCheckScreen), findsOneWidget);
    expect(find.text('AutoCheck Vehicle History Report'), findsOneWidget);
    final inputField = find.byKey(const ValueKey('autocheck_vin_stock_input'));
    final pullBtn =
        find.byKey(const ValueKey('pull_autocheck_report_button'));
    expect(inputField, findsOneWidget);
    expect(pullBtn, findsOneWidget);

    // 2. Enter Dealership Stock Number ("Stock #LZ681B") and pull AutoCheck History Report via Auto iPacket
    await tester.enterText(inputField, 'Stock #LZ681B');
    await tester.tap(pullBtn);
    await tester.pumpAndSettle();

    expect(pulledQueries, ['LZ681B']);
    expect(
      find.byKey(const ValueKey('autocheck_result_header_card')),
      findsOneWidget,
    );
    expect(find.text('2025 Ford Ranger Raptor'), findsOneWidget);
    expect(find.text('94 / 100'), findsOneWidget);
    expect(find.text('Similar Vehicles: 91–96'), findsOneWidget);
    expect(find.text('1 Owner'), findsOneWidget);
    expect(
      find.text('AutoCheck Buyback Protection Eligible'),
      findsOneWidget,
    );
    expect(
      find.text('Multiple Point Vehicle Inspection'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('recent_autocheck_chip_1FTER4LR0SLE06844')),
      findsOneWidget,
    );

    // 3. Tap "Download AutoCheck Report" -> converts & saves PDF to device Downloads folder
    final downloadBtn =
        find.byKey(const ValueKey('download_autocheck_report_button'));
    expect(downloadBtn, findsOneWidget);
    await tester.ensureVisible(downloadBtn);
    await tester.tap(downloadBtn);
    await tester.pumpAndSettle();

    expect(savedDownloads.length, 1);
    expect(
      savedDownloads.first['fileName'],
      'AutoCheck-1FTER4LR0SLE06844.pdf',
    );
    expect(savedDownloads.first['mimeType'], 'application/pdf');
    expect(
      find.text(
        'Saved AutoCheck-1FTER4LR0SLE06844.pdf to Downloads/AutoCheck-1FTER4LR0SLE06844.pdf',
      ),
      findsOneWidget,
    );

    // 4. Also verify pulling by 17-character VIN works and compact mobile NavigationBar renders 6 tabs cleanly
    ScaffoldMessenger.of(tester.element(downloadBtn)).clearSnackBars();
    await tester.ensureVisible(find.text('AutoCheck Vehicle History Report'));
    await tester.pumpAndSettle();
    await tester.enterText(inputField, '1FTER4LR0SLE06844');
    await tester.pumpAndSettle();
    await tester.tap(pullBtn);
    await tester.pumpAndSettle();
    expect(pulledQueries, ['LZ681B', '1FTER4LR0SLE06844']);

    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mobile_hamburger_menu_button')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('mobile_hamburger_menu_button')));
    await tester.pumpAndSettle();
    expect(find.text('AutoCheck Report'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    AutoCheckService.resetMocksAndCacheForTest();
    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(docChannel, null);
  });

  testWidgets(
      'Mobile layout uses a clean collapsible hamburger menu instead of an overcrowded bottom bar and navigates all 7 pages',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [
        {
          'id': 'guest_nav_1',
          'name': 'Mobile Nav Guest',
          'phone': '302-555-0199',
          'target': {'make': 'Ford', 'model': 'Explorer'},
          'createdAt': '2026-12-18T12:00:00.000Z',
        },
      ],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    // No overcrowded bottom navigation bar on mobile
    expect(find.byKey(const ValueKey('mobile_bottom_nav_bar')), findsNothing);
    final hamburgerFinder =
        find.byKey(const ValueKey('mobile_hamburger_menu_button'));
    expect(hamburgerFinder, findsOneWidget);

    const drawerItems = <({String key, String label})>[
      (key: 'drawer_nav_guest_input', label: 'Guest & Vehicle Input'),
      (key: 'drawer_nav_monitored_guests', label: 'Monitored Guests'),
      (key: 'drawer_nav_vin_recalls', label: 'VIN Recall Check'),
      (key: 'drawer_nav_window_sticker', label: 'Window Sticker'),
      (key: 'drawer_nav_inventory_search', label: 'Inventory Search'),
      (key: 'drawer_nav_autocheck', label: 'AutoCheck Report'),
      (key: 'drawer_nav_calculator', label: 'Calculator'),
    ];

    // Open collapsible hamburger drawer on 390x844 mobile viewport
    await tester.tap(hamburgerFinder);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mobile_navigation_drawer')),
      findsOneWidget,
    );

    for (final item in drawerItems) {
      final itemFinder = find.byKey(ValueKey(item.key));
      expect(itemFinder, findsOneWidget);
      expect(
        find.descendant(of: itemFinder, matching: find.text(item.label)),
        findsOneWidget,
      );
    }

    // Verify guest count badge is preserved on Monitored Guests
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('drawer_nav_monitored_guests')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );

    // Close button collapses the hamburger drawer cleanly
    await tester.tap(find.byKey(const ValueKey('mobile_drawer_close_button')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mobile_navigation_drawer')),
      findsNothing,
    );

    // Verify narrow 360x800 Android phone viewport navigates cleanly across all 7 pages
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();

    Future<void> selectFromHamburger(String itemKey) async {
      await tester.tap(hamburgerFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey(itemKey)));
      await tester.pumpAndSettle();
    }

    await selectFromHamburger('drawer_nav_monitored_guests');
    expect(find.byType(GuestListScreen), findsOneWidget);

    await selectFromHamburger('drawer_nav_vin_recalls');
    expect(find.byType(VinRecallScreen), findsOneWidget);

    await selectFromHamburger('drawer_nav_window_sticker');
    expect(find.byType(WindowStickerScreen), findsOneWidget);

    await selectFromHamburger('drawer_nav_inventory_search');
    expect(find.byType(InventorySearchScreen), findsOneWidget);

    await selectFromHamburger('drawer_nav_autocheck');
    expect(find.byType(AutoCheckScreen), findsOneWidget);

    await selectFromHamburger('drawer_nav_calculator');
    expect(find.byType(CalculatorScreen), findsOneWidget);

    await selectFromHamburger('drawer_nav_guest_input');
    expect(find.byType(HomeIntakeScreen), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  test(
      'Vehicles on Recall Watch are checked twice daily at 8:30 AM and 2:00 PM (and skipped during 7:30 AM search) to detect recall fixes',
      () async {
    LocalScoutEngine.resetForTest();
    NhtsaRecallService.resetMocksForTest();

    const morningFixVin = '5LMMP9JK1TGL77101';
    const afternoonFixVin = '1FM5K8DF3TGA77202';

    final unitMorning = <String, dynamic>{
      'vin': morningFixVin,
      'stockNumber': 'L77101',
      'title': '2026 Lincoln Nautilus Reserve II AWD',
      'year': 2026,
      'make': 'Lincoln',
      'model': 'Nautilus',
      'trim': 'Reserve II',
      'condition': 'New',
      'price': 64200.0,
      'location': 'Boulevard Ford Lincoln of Lewes',
      'drivetrain': 'AWD',
    };

    final unitAfternoon = <String, dynamic>{
      'vin': afternoonFixVin,
      'stockNumber': 'F77202',
      'title': '2026 Ford Explorer Platinum 4WD',
      'year': 2026,
      'make': 'Ford',
      'model': 'Explorer',
      'trim': 'Platinum',
      'condition': 'New',
      'price': 57900.0,
      'location': 'Preston Ford of Denton',
      'drivetrain': '4WD',
    };

    final guest1 = await LocalScoutEngine.createGuest(
      name: 'Claire Bennett',
      phone: '(302) 555-0171',
      make: 'Lincoln',
      model: 'Nautilus',
      mockCandidatesOverride: [unitMorning],
    );
    final guest2 = await LocalScoutEngine.createGuest(
      name: 'Marcus Vance',
      phone: '(410) 555-0182',
      make: 'Ford',
      model: 'Explorer',
      mockCandidatesOverride: [unitAfternoon],
    );
    // Keep both guests active with offline mock Preston catalog so 7:30 AM & 2:00 PM full batch scans run deterministically
    LocalScoutEngine.setMockPrestonCatalogForTest([
      unitMorning,
      unitAfternoon,
    ]);
    LocalScoutEngine.setMockWebsiteVinsVerifierForTest(
      (vins) async => <String, Map<String, dynamic>>{
        morningFixVin: unitMorning,
        afternoonFixVin: unitAfternoon,
      },
    );
    await LocalScoutEngine.clearCalendarEvents();

    bool morningVinHasFix = false;
    bool afternoonVinHasFix = false;
    final checkedVinsLog = <String>[];

    NhtsaRecallService.mockCheckHandler = (String queriedVin) async {
      checkedVinsLog.add(queriedVin);
      final isMorning = queriedVin == morningFixVin;
      final fixReady = isMorning ? morningVinHasFix : afternoonVinHasFix;
      final campaign = isMorning ? '26V688000' : '26V712000';
      final oem = isMorning ? '26S75' : '26S91';

      return VinRecallCheckResult(
        id: 'chk-$queriedVin',
        vin: queriedVin,
        nhtsaUrl: 'https://www.nhtsa.gov/recalls?vin=$queriedVin',
        checkedAt: DateTime.now().toUtc().toIso8601String(),
        vehicleTitle: isMorning
            ? '2026 Lincoln Nautilus Reserve II'
            : '2026 Ford Explorer Platinum',
        vehicle: DecodedVinVehicle(
          vin: queriedVin,
          year: 2026,
          make: isMorning ? 'Lincoln' : 'Ford',
          model: isMorning ? 'Nautilus' : 'Explorer',
        ),
        hasRecalls: true,
        recallCount: 1,
        incompleteCount: 1,
        completeCount: 0,
        verdictHeadline: fixReady
            ? '1 Open Recall (Remedy Available)'
            : '1 Open Recall (Remedy Not Yet Available)',
        geminiSummary: fixReady
            ? 'Manufacturer recall fix is now available.'
            : 'Remedy is currently under development.',
        recommendedAction:
            fixReady ? 'Schedule repair and call guest.' : 'Hold on Recall Watch.',
        recalls: [
          NhtsaRecallCampaign(
            campaignNumber: campaign,
            oemRecallNumber: oem,
            manufacturer: 'Ford Motor Company',
            component: 'POWERTRAIN CONTROL MODULE',
            remedy: fixReady
                ? 'Dealers will update the PCM software free of charge.'
                : 'Remedy is not yet available.',
            completionStatus: fixReady ? 'incomplete' : 'incomplete_no_remedy',
            remedyAvailable: fixReady,
          ),
        ],
      );
    };

    // Place both vehicles on Recall Watch while neither recall has a fix yet
    final place1 = await LocalScoutEngine.setMatchRecallWatch(
      guestId: guest1.guest.id,
      vin: morningFixVin,
      watch: true,
    );
    final place2 = await LocalScoutEngine.setMatchRecallWatch(
      guestId: guest2.guest.id,
      vin: afternoonFixVin,
      watch: true,
    );
    expect(place1.match.recallWatchStatus, 'watching_waiting_for_fix');
    expect(
      place1.match.recallWatchSummary,
      contains('Checked Daily at 8:30 AM & 2:00 PM'),
    );
    expect(place2.match.recallWatchStatus, 'watching_waiting_for_fix');
    checkedVinsLog.clear();

    // Publish fix for Vehicle #1 overnight before 7:30 AM
    morningVinHasFix = true;

    // 1. At 7:30 AM: general inventory search slot runs, Recall Watch MUST NOT run yet (waits for 8:30 AM!)
    final tick730 = await LocalScoutEngine.runScheduledClockTick(
      nowOverride: DateTime(2026, 12, 19, 7, 30),
    );
    expect(tick730.guestSearchRan, isTrue);
    expect(tick730.recallWatchRan, isFalse);
    expect(tick730.recallFixesTriggered, 0);
    expect(checkedVinsLog, isEmpty);

    // 2. At 8:29 AM: 1 minute before 8:30 AM slot -> Recall Watch still has NOT fired
    final tick829 = await LocalScoutEngine.runScheduledClockTick(
      nowOverride: DateTime(2026, 12, 19, 8, 29),
    );
    expect(tick829.recallWatchRan, isFalse);
    expect(checkedVinsLog, isEmpty);

    // 3. At 8:30 AM: First daily Recall Watch check fires! Checks both watched VINs and triggers fix alert + calendar call for Vehicle #1
    final tick830 = await LocalScoutEngine.runScheduledClockTick(
      nowOverride: DateTime(2026, 12, 19, 8, 30),
    );
    expect(tick830.recallWatchRan, isTrue);
    expect(tick830.recallFixesTriggered, 1);
    expect(
      LocalScoutEngine.lastRecallWatchCheckSlot,
      '8:30 AM Recall Watch Check',
    );
    expect(
      checkedVinsLog,
      containsAll(<String>[morningFixVin, afternoonFixVin]),
    );
    expect(
      MatchNotificationService.instance.notifications.any(
        (n) =>
            n.isRecallFixAlert &&
            n.vin == morningFixVin &&
            n.message ==
                'Claire Bennett - Recall Fix Available - Lincoln Nautilus',
      ),
      isTrue,
    );
    expect(
      CalendarService.instance.events.any(
        (e) =>
            e.guestId == guest1.guest.id &&
            e.title ==
                'Call Claire Bennett — Recall Fix Available: Lincoln Nautilus',
      ),
      isTrue,
    );

    // 4. At 8:45 AM: duplicate tick within same 8:30 AM window is idempotent and does not re-query NHTSA
    checkedVinsLog.clear();
    final tick845 = await LocalScoutEngine.runScheduledClockTick(
      nowOverride: DateTime(2026, 12, 19, 8, 45),
    );
    expect(tick845.recallWatchRan, isFalse);
    expect(checkedVinsLog, isEmpty);

    // Publish fix for Vehicle #2 at midday before 2:00 PM
    afternoonVinHasFix = true;

    // 5. At 1:59 PM: 1 minute before 2:00 PM slot -> afternoon Recall Watch check has NOT fired yet
    final tick1359 = await LocalScoutEngine.runScheduledClockTick(
      nowOverride: DateTime(2026, 12, 19, 13, 59),
    );
    expect(tick1359.recallWatchRan, isFalse);
    expect(checkedVinsLog, isEmpty);

    // 6. At 2:00 PM: Second daily Recall Watch check fires! Checks remaining watched Vehicle #2 and triggers fix alert + calendar call
    final tick1400 = await LocalScoutEngine.runScheduledClockTick(
      nowOverride: DateTime(2026, 12, 19, 14, 0),
    );
    expect(tick1400.recallWatchRan, isTrue);
    expect(tick1400.recallFixesTriggered, 1);
    expect(
      LocalScoutEngine.lastRecallWatchCheckSlot,
      '2:00 PM Recall Watch Check',
    );
    // Vehicle #1 was already fix-notified at 8:30 AM, so 2:00 PM only checks Vehicle #2!
    expect(checkedVinsLog, [afternoonFixVin]);
    expect(
      MatchNotificationService.instance.notifications.any(
        (n) =>
            n.isRecallFixAlert &&
            n.vin == afternoonFixVin &&
            n.message == 'Marcus Vance - Recall Fix Available - Ford Explorer',
      ),
      isTrue,
    );
    expect(
      CalendarService.instance.events.any(
        (e) =>
            e.guestId == guest2.guest.id &&
            e.title ==
                'Call Marcus Vance — Recall Fix Available: Ford Explorer',
      ),
      isTrue,
    );

    // 7. At 2:20 PM: duplicate tick within same 2:00 PM window is idempotent
    checkedVinsLog.clear();
    final tick1420 = await LocalScoutEngine.runScheduledClockTick(
      nowOverride: DateTime(2026, 12, 19, 14, 20),
    );
    expect(tick1420.recallWatchRan, isFalse);
    expect(checkedVinsLog, isEmpty);
    expect(
      LocalScoutEngine.completedRecallWatchSlots,
      containsAll(<String>['2026-12-19_08:30', '2026-12-19_14:00']),
    );

    NhtsaRecallService.resetMocksForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
  });

  testWidgets(
      'Calendar permission stays permanently active across app restarts, permanent Google login, and cloud sync without re-asking on every app open',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    const calChannel = MethodChannel('com.prestonmotor.scout/calendar');
    const authChannel = MethodChannel('com.prestonmotor.scout/google_auth');

    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'notifications': [],
      'calendarEvents': [],
      'settings': {},
    });

    bool nativePrefsPermanentGranted = false;
    bool nativePrefsPromptDismissed = false;
    bool simulatedOsPermissionGranted = false;
    int osPermissionPromptCount = 0;

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      calChannel,
      (call) async {
        if (call.method == 'hasCalendarPermission') {
          return simulatedOsPermissionGranted;
        }
        if (call.method == 'getPersistedCalendarPermissionState') {
          return <String, dynamic>{
            'osPermissionGranted': simulatedOsPermissionGranted,
            'permanentGranted':
                simulatedOsPermissionGranted || nativePrefsPermanentGranted,
            'promptDismissed':
                simulatedOsPermissionGranted ||
                    nativePrefsPermanentGranted ||
                    nativePrefsPromptDismissed,
          };
        }
        if (call.method == 'savePersistedCalendarPermissionState') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          if (args['permanentGranted'] == true) {
            nativePrefsPermanentGranted = true;
            nativePrefsPromptDismissed = true;
          }
          if (args['promptDismissed'] == true) {
            nativePrefsPromptDismissed = true;
          }
          return true;
        }
        if (call.method == 'requestCalendarPermission') {
          osPermissionPromptCount++;
          simulatedOsPermissionGranted = true;
          nativePrefsPermanentGranted = true;
          nativePrefsPromptDismissed = true;
          return true;
        }
        return null;
      },
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      authChannel,
      (call) async {
        if (call.method == 'getSigningInfo') {
          return <String, dynamic>{
            'packageName': 'com.prestonmotor.preston_guest_scout',
            'sha1': 'B8:7A:2C:C7:D7:FF:EF:D1:74:0E:A2:B5:36:2E:84:E3:3A:22:85:DC',
          };
        }
        if (call.method == 'restoreGoogleSession') {
          return <String, dynamic>{'signedIn': false};
        }
        return null;
      },
    );

    // 1. First ever app open on fresh install: prompts once and locks in permanent Calendar Permission
    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    expect(osPermissionPromptCount, 1);
    expect(CalendarService.instance.permissionGranted, isTrue);
    expect(CalendarService.instance.keepPermissionPermanently, isTrue);
    expect(CalendarService.instance.shouldShowPermissionDialog, isFalse);
    expect(find.text('Allow Calendar Access?'), findsNothing);

    // 2. Simulate full cold restart #2 (and even simulate OS hasCalendarPermission returning false
    // temporarily at boot): Calendar Permission MUST stay active permanently with ZERO prompts!
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();
    simulatedOsPermissionGranted = false;

    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    expect(osPermissionPromptCount, 1); // Still 1 — did NOT re-ask on 2nd open!
    expect(CalendarService.instance.permissionGranted, isTrue);
    expect(CalendarService.instance.keepPermissionPermanently, isTrue);
    expect(CalendarService.instance.shouldShowPermissionDialog, isFalse);
    expect(find.text('Allow Calendar Access?'), findsNothing);

    // 3. Simulate full cold restart #3 where local JSON store was cleared/fresh on a second device,
    // but user has a permanent Google login session -> Calendar Permission activates immediately
    // from permanent login with ZERO prompts!
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();
    nativePrefsPermanentGranted = false;
    nativePrefsPromptDismissed = false;
    simulatedOsPermissionGranted = false;

    persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'notifications': [],
      'calendarEvents': [],
      'settings': {
        'googleAuthSession': {
          'signedIn': true,
          'keepSignedInPermanently': true,
          'email': 'advisor@prestonmotor.com',
          'displayName': 'Preston Advisor',
          'accessToken': 'ya29.mock-permanent-token',
          'expiresAtMs':
              DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
          'authMethod': 'web_bridge_pkce',
        },
      },
    });

    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    expect(osPermissionPromptCount, 1); // Still 1 — permanent login activated Calendar with 0 prompts!
    expect(GoogleDriveSyncService.instance.isSignedIn, isTrue);
    expect(CalendarService.instance.permissionGranted, isTrue);
    expect(CalendarService.instance.keepPermissionPermanently, isTrue);
    expect(CalendarService.instance.shouldShowPermissionDialog, isFalse);
    expect(find.text('Allow Calendar Access?'), findsNothing);

    // Verify cloud snapshot exports & merges permanent calendar permission across devices
    final exportedSnap = await LocalScoutEngine.exportCloudSnapshot();
    final exportedSettings =
        Map<String, dynamic>.from(exportedSnap['settings'] as Map);
    expect(exportedSettings['calendarPermissionGranted'], isTrue);
    expect(exportedSettings['keepCalendarPermissionPermanently'], isTrue);

    await tester.pump(const Duration(seconds: 1));
    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(calChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(authChannel, null);
  });

  testWidgets(
      'Zenvest Sky-Mist, Frosted Iridescent Pearl-Glass & Obsidian Pill theme applies across shell, cards, buttons, and dark mode toggle',
      (WidgetTester tester) async {
    const storeChannel = MethodChannel('com.prestonmotor.guest_scout/store');
    const calChannel = MethodChannel('com.prestonmotor.guest_scout/calendar');

    LocalScoutEngine.resetForTest();
    CalendarService.instance.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();

    final persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {
        'calendarPermissionGranted': true,
        'keepCalendarPermissionPermanently': true,
        'calendarPromptDismissed': true,
      },
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        return true;
      },
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      calChannel,
      (call) async {
        if (call.method == 'hasCalendarPermission') return true;
        return true;
      },
    );

    // 1. Verify light theme design tokens (Obsidian Pill primary, crisp white cards, transparent AppBar over SkyMistBackground)
    final lightTheme = AppTheme.light();
    expect(lightTheme.colorScheme.primary, AppTheme.obsidianInk);
    expect(lightTheme.colorScheme.onPrimary, AppTheme.pureWhite);
    expect(lightTheme.colorScheme.surface, AppTheme.pureWhite);
    expect(lightTheme.appBarTheme.backgroundColor, Colors.transparent);
    final cardShape = lightTheme.cardTheme.shape as RoundedRectangleBorder;
    expect(cardShape.borderRadius, BorderRadius.circular(24));

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    expect(find.byType(SkyMistBackground), findsOneWidget);
    expect(
      find.byKey(const ValueKey('mobile_hamburger_menu_button')),
      findsOneWidget,
    );

    // 2. Toggle Dark Mode -> Midnight Cloud Mist counterpart activates cleanly
    await tester.tap(find.byTooltip('Switch to Dark Mode'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Switch to Light Mode'), findsOneWidget);
    final darkTheme = AppTheme.dark();
    expect(darkTheme.colorScheme.surface, AppTheme.darkCard);
    expect(darkTheme.appBarTheme.backgroundColor, Colors.transparent);

    await tester.pump(const Duration(seconds: 1));
    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(calChannel, null);
  });

  testWidgets(
      'Side panel text size increases on tablet and desktop layouts only while mobile uses collapsible hamburger menu',
      (WidgetTester tester) async {
    const storeChannel = MethodChannel('com.prestonmotor.guest_scout/store');
    const calChannel = MethodChannel('com.prestonmotor.guest_scout/calendar');

    LocalScoutEngine.resetForTest();
    CalendarService.instance.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();

    final persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {
        'calendarPermissionGranted': true,
        'keepCalendarPermissionPermanently': true,
        'calendarPromptDismissed': true,
      },
    });

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        return true;
      },
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      calChannel,
      (call) async {
        if (call.method == 'hasCalendarPermission') return true;
        return true;
      },
    );

    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // 1. Mobile layout (390x844): shows collapsible hamburger menu instead of side rail
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('mobile_hamburger_menu_button')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('tablet_desktop_side_rail')), findsNothing);

    // 2. Portrait Tablet layout (768x1024): shows side panel rail with increased 14.5px text
    tester.view.physicalSize = const Size(768, 1024);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('mobile_hamburger_menu_button')),
      findsNothing,
    );
    final portraitTabletRail = tester.widget<NavigationRail>(
      find.byKey(const ValueKey('tablet_desktop_side_rail')),
    );
    expect(portraitTabletRail.extended, isFalse);
    expect(portraitTabletRail.selectedLabelTextStyle?.fontSize, 14.5);
    expect(portraitTabletRail.unselectedLabelTextStyle?.fontSize, 14.5);

    // 3. Landscape Tablet layout (1024x768): shows extended side panel with increased 16.0px text
    tester.view.physicalSize = const Size(1024, 768);
    await tester.pumpAndSettle();

    final landscapeTabletRail = tester.widget<NavigationRail>(
      find.byKey(const ValueKey('tablet_desktop_side_rail')),
    );
    expect(landscapeTabletRail.extended, isTrue);
    expect(landscapeTabletRail.selectedLabelTextStyle?.fontSize, 16.0);
    expect(landscapeTabletRail.unselectedLabelTextStyle?.fontSize, 16.0);

    // 4. Standard Desktop layout (1280x900): shows extended side panel with increased 17.0px text
    tester.view.physicalSize = const Size(1280, 900);
    await tester.pumpAndSettle();

    final desktopRail = tester.widget<NavigationRail>(
      find.byKey(const ValueKey('tablet_desktop_side_rail')),
    );
    expect(desktopRail.extended, isTrue);
    expect(desktopRail.selectedLabelTextStyle?.fontSize, 17.0);
    expect(desktopRail.unselectedLabelTextStyle?.fontSize, 17.0);

    // 5. Wide Desktop layout (1920x1080): shows extended side panel with increased 18.0px text
    tester.view.physicalSize = const Size(1920, 1080);
    await tester.pumpAndSettle();

    final wideDesktopRail = tester.widget<NavigationRail>(
      find.byKey(const ValueKey('tablet_desktop_side_rail')),
    );
    expect(wideDesktopRail.extended, isTrue);
    expect(wideDesktopRail.selectedLabelTextStyle?.fontSize, 18.0);
    expect(wideDesktopRail.unselectedLabelTextStyle?.fontSize, 18.0);

    await tester.pump(const Duration(seconds: 1));
    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(calChannel, null);
  });

  test(
      'DocumentEquivalentService decodes compressed ToUnicode PDF window stickers and ranks equivalents strictly by Make/Model, Year, then Price',
      () {
    // 1. Build a self-contained FlateDecode + ToUnicode CMap window sticker PDF
    //    mirroring PDFsharp Identity-H streams (including PDF417 barcode strings & EPA fuel text).
    const cmapStreamText = '''
/CIDInit /ProcSet findresource begin
12 dict begin
begincmap
1 begincodespacerange
<0000> <FFFF>
endcodespacerange
3 beginbfrange
<0010> <0019> <0030>
<0021> <003A> <0041>
<0041> <005A> <0061>
endbfrange
6 beginbfchar
<0003> <0020>
<0004> <0024>
<0005> <002C>
<0006> <002E>
<0007> <0022>
<0008> <002F>
endbfchar
endcmap
''';

    String encodeTwoByteCidHex(String ascii) {
      final sb = StringBuffer('<');
      for (final code in ascii.codeUnits) {
        int cid = 0x0003;
        if (code >= 0x30 && code <= 0x39) {
          cid = 0x0010 + (code - 0x30);
        } else if (code >= 0x41 && code <= 0x5A) {
          cid = 0x0021 + (code - 0x41);
        } else if (code >= 0x61 && code <= 0x7A) {
          cid = 0x0041 + (code - 0x61);
        } else if (code == 0x24) {
          cid = 0x0004;
        } else if (code == 0x2C) {
          cid = 0x0005;
        } else if (code == 0x2E) {
          cid = 0x0006;
        } else if (code == 0x22) {
          cid = 0x0007;
        } else if (code == 0x2F) {
          cid = 0x0008;
        }
        sb.write(cid.toRadixString(16).padLeft(4, '0').toUpperCase());
      }
      sb.write('>');
      return sb.toString();
    }

    const syntheticStickerText =
        'ADLLLDAEC53MV183M 36L8AHUMTNHNCN90G '
        'You spend \$2,000 more in fuel costs over 5 years compared to the average new vehicle. '
        'Annual fuel cost \$2,100 based on 15,000 miles per year 3YR/36,000 BUMPER '
        'VEHICLE DESCRIPTION EXPLORER 2027 EXPLORER ACTIVE 4WD '
        'EXTERIOR 119" WHEELBASE CARBONIZED GRAY METALLIC '
        'INTERIOR DARK SPACE GRAY ACTIVEX 2.3L ECOBOOST I-4 ENGINE '
        'STANDARD EQUIPMENT INCLUDED AT NO EXTRA CHARGE '
        'BASE PRICE \$44,760.00 ACTIVE COMFORT PACKAGE 3,145.00 '
        'TOTAL MSRP \$47,410.00 1FMUK8DHXVGB03592';

    final contentStreamText =
        'BT /F1 10 Tf 72 720 Td ${encodeTwoByteCidHex(syntheticStickerText)} Tj ET';

    const zlibEnc = ZLibEncoder();
    final compressedCmap =
        zlibEnc.encode(latin1.encode(cmapStreamText));
    final compressedContent =
        zlibEnc.encode(latin1.encode(contentStreamText));

    final syntheticPdfBytes = Uint8List.fromList(<int>[
      ...latin1.encode(
        '%PDF-1.4\n1 0 obj\n<</Filter/FlateDecode/Length ${compressedCmap.length}>>\nstream\n',
      ),
      ...compressedCmap,
      ...latin1.encode(
        '\nendstream\nendobj\n2 0 obj\n<</Filter/FlateDecode/Length ${compressedContent.length}>>\nstream\n',
      ),
      ...compressedContent,
      ...latin1.encode('\nendstream\nendobj\n%%EOF\n'),
    ]);

    final pdfBuffersToVerify = <(String, Uint8List)>[
      ('Synthetic_Flate_ToUnicode_Sticker.pdf', syntheticPdfBytes),
    ];

    final realSamplePdf = File(
      '/home/antigravity/upload/06e2dab3-8ece-4c97-aab7-b5c93d871949/Jeff_Horton_Sample_Car.pdf',
    );
    if (realSamplePdf.existsSync()) {
      pdfBuffersToVerify.add((
        'Jeff_Horton_Sample_Car.pdf',
        realSamplePdf.readAsBytesSync(),
      ));
    }

    for (final entry in pdfBuffersToVerify) {
      final fileName = entry.$1;
      final pdfBytes = entry.$2;
      final extractedText = DocumentEquivalentService.extractReadableTextFromBytes(
        pdfBytes,
        fileName,
        'application/pdf',
      );
      expect(
        extractedText.toUpperCase(),
        contains('2027 EXPLORER ACTIVE 4WD'),
        reason: 'Failed decoding ToUnicode PDF text for $fileName',
      );
      expect(extractedText.toUpperCase(), contains('TOTAL MSRP'));

      final vin =
          DocumentEquivalentService.extractFirstValidVinFromText(extractedText);
      expect(
        vin,
        '1FMUK8DHXVGB03592',
        reason: 'Barcode noise must not beat ISO-3779 valid VIN in $fileName',
      );

      final vinDecoded = DocumentEquivalentService.decodeVinLocally(vin);
      expect(vinDecoded?['make'], 'Ford');
      expect(vinDecoded?['year'], 2027);

      final fb = DocumentEquivalentService.buildFallbackProfile(
        fileName: fileName,
        readableText: extractedText,
        vinDecoded: vinDecoded,
      );
      expect(fb.profile.make, 'Ford');
      expect(fb.profile.model, 'Explorer');
      expect(fb.profile.year, 2027);
      expect(fb.profile.trim, 'Active');
      expect(fb.profile.drivetrain, '4WD');
      expect(fb.profile.targetPrice, 47410.0);
      expect(fb.profile.exteriorColor, 'Carbonized Gray');

      // 2. Verify strict Make & Model -> Year -> Price equivalence ordering
      final catalog = <Map<String, dynamic>>[
        {
          'vin': 'PALISADE_2027',
          'title': '2027 Hyundai Palisade Calligraphy AWD',
          'year': 2027,
          'make': 'Hyundai',
          'model': 'Palisade',
          'trim': 'Calligraphy',
          'condition': 'New',
          'price': 47410.0,
          'drivetrain': 'AWD',
          'exteriorColor': 'Carbonized Gray',
          'highlights': [
            'Heated Seats',
            'Apple CarPlay',
            'Android Auto',
            '3rd Row Seating',
            'Blind Spot Monitor',
            'Remote Start',
          ],
        },
        {
          'vin': 'CX90_2027',
          'title': '2027 Mazda CX-90 Turbo Preferred AWD',
          'year': 2027,
          'make': 'Mazda',
          'model': 'CX-90',
          'trim': 'Preferred',
          'condition': 'New',
          'price': 47400.0,
          'drivetrain': 'AWD',
          'exteriorColor': 'Machine Gray',
        },
        {
          'vin': 'EXPLORER_2022',
          'title': '2022 Ford Explorer XLT 4WD',
          'year': 2022,
          'make': 'Ford',
          'model': 'Explorer',
          'trim': 'XLT',
          'condition': 'Pre-Owned',
          'price': 28900.0,
          'drivetrain': '4WD',
          'exteriorColor': 'Oxford White',
        },
        {
          'vin': 'EXPLORER_2026_EXPENSIVE',
          'title': '2026 Ford Explorer ST 4WD',
          'year': 2026,
          'make': 'Ford',
          'model': 'Explorer',
          'trim': 'ST',
          'condition': 'New',
          'price': 58900.0,
          'drivetrain': '4WD',
          'exteriorColor': 'Agate Black',
        },
        {
          'vin': 'EXPLORER_2025_EXACT_PRICE',
          'title': '2025 Ford Explorer Active 4WD',
          'year': 2025,
          'make': 'Ford',
          'model': 'Explorer',
          'trim': 'Active',
          'condition': 'New',
          'price': 47350.0,
          'drivetrain': '4WD',
          'exteriorColor': 'Carbonized Gray Metallic',
        },
        {
          'vin': 'EXPLORER_2026_CLOSE_PRICE',
          'title': '2026 Ford Explorer Active 4WD',
          'year': 2026,
          'make': 'Ford',
          'model': 'Explorer',
          'trim': 'Active',
          'condition': 'New',
          'price': 46950.0,
          'drivetrain': '4WD',
          'exteriorColor': 'Iconic Silver',
        },
        {
          'vin': 'F150_2027',
          'title': '2027 Ford F-150 XLT 4WD',
          'year': 2027,
          'make': 'Ford',
          'model': 'F-150',
          'trim': 'XLT',
          'condition': 'New',
          'price': 47410.0,
          'drivetrain': '4WD',
          'exteriorColor': 'Carbonized Gray',
        },
      ];

      final ranked = DocumentEquivalentService.scoreInventoryEquivalence(
        fb.profile,
        catalog,
      );

      // All 4 in-stock Ford Explorers MUST occupy spots #1-#4 ahead of non-Explorers,
      // ordered by closest Year (2026 -> 2025 -> 2022) and then closest Price ($46,950 before $58,900).
      expect(ranked[0].vin, 'EXPLORER_2026_CLOSE_PRICE');
      expect(ranked[1].vin, 'EXPLORER_2026_EXPENSIVE');
      expect(ranked[2].vin, 'EXPLORER_2025_EXACT_PRICE');
      expect(ranked[3].vin, 'EXPLORER_2022');
      expect(ranked[3].similarityScore, greaterThan(ranked[4].similarityScore));
      expect(ranked.last.vin, 'F150_2027');
    }
  });

  test(
      'PaymentCalculatorService includes all 50 US states plus DC vehicle tax rates and accurately calculates monthly payment across APR, term, and down payment cases',
      () {
    // 1. All 50 US states + DC = 51 unique jurisdictions
    expect(PaymentCalculatorService.usStates.length, 51);
    final uniqueCodes =
        PaymentCalculatorService.usStates.map((s) => s.code).toSet();
    expect(uniqueCodes.length, 51);

    // Key dealership state rates
    expect(
      PaymentCalculatorService.stateByCode('MD').vehicleTaxRatePercent,
      6.00,
    );
    expect(
      PaymentCalculatorService.stateByCode('DE').vehicleTaxRatePercent,
      4.25,
    );
    expect(
      PaymentCalculatorService.stateByCode('VA').vehicleTaxRatePercent,
      4.15,
    );
    expect(
      PaymentCalculatorService.stateByCode('PA').vehicleTaxRatePercent,
      6.00,
    );
    expect(
      PaymentCalculatorService.stateByCode('MT').vehicleTaxRatePercent,
      0.00,
    );

    // 2. Standard amortized monthly payment with Maryland 6.00% excise tax, $800 dealer processing fee, and $750 tag & title fee:
    //    Taxable purchase price = $40,000 + $800 processing fee = $40,800
    //    MD 6% tax = $40,800 * 0.06 = $2,448
    //    Total before down = $40,800 + $2,448 + $750 tag/title = $43,998 - $5,000 down = $38,998 financed
    //    6.00% APR (r = 0.005) over 60 months -> M = $753.94
    final mdCalc = PaymentCalculatorService.calculate(
      vehiclePrice: 40000,
      stateCode: 'MD',
      aprPercent: 6.0,
      termMonths: 60,
      downPayment: 5000,
    );
    expect(mdCalc.dealerProcessingFee, 800.0);
    expect(mdCalc.tagAndTitleFee, 750.0);
    expect(mdCalc.taxablePurchasePrice, 40800.0);
    expect(mdCalc.taxAmount, closeTo(2448.0, 0.01));
    expect(mdCalc.amountFinanced, closeTo(38998.0, 0.01));
    expect(mdCalc.monthlyPayment, closeTo(753.94, 0.01));
    expect(mdCalc.totalInterest, closeTo(6238.44, 0.02));

    // 3. Same vehicle in Delaware (4.25% document fee on $40,800 = $1,734) + $750 tag/title -> $38,284 financed -> $740.14/mo
    final deCalc = PaymentCalculatorService.calculate(
      vehiclePrice: 40000,
      stateCode: 'DE',
      aprPercent: 6.0,
      termMonths: 60,
      downPayment: 5000,
    );
    expect(deCalc.dealerProcessingFee, 800.0);
    expect(deCalc.tagAndTitleFee, 750.0);
    expect(deCalc.taxAmount, closeTo(1734.0, 0.01));
    expect(deCalc.amountFinanced, closeTo(38284.0, 0.01));
    expect(deCalc.monthlyPayment, closeTo(740.14, 0.02));

    // 4. 0% Promotional APR divides amount financed ($36,000 + $800 + $750 - $3,600 = $33,950) evenly with $0 interest
    final zeroApr = PaymentCalculatorService.calculate(
      vehiclePrice: 36000,
      stateCode: 'MT', // 0% tax
      aprPercent: 0.0,
      termMonths: 72,
      downPayment: 3600,
    );
    expect(zeroApr.dealerProcessingFee, 800.0);
    expect(zeroApr.tagAndTitleFee, 750.0);
    expect(zeroApr.taxAmount, 0.0);
    expect(zeroApr.amountFinanced, 33950.0);
    expect(zeroApr.monthlyPayment, closeTo(471.53, 0.01));
    expect(zeroApr.totalInterest, 0.0);

    // 5. Down payment exceeding vehicle + fees + tax clamps amount financed and monthly payment to $0
    final paidInFull = PaymentCalculatorService.calculate(
      vehiclePrice: 20000,
      stateCode: 'MD',
      aprPercent: 5.9,
      termMonths: 48,
      downPayment: 25000,
    );
    expect(paidInFull.dealerProcessingFee, 800.0);
    expect(paidInFull.tagAndTitleFee, 750.0);
    expect(paidInFull.amountFinanced, 0.0);
    expect(paidInFull.monthlyPayment, 0.0);
    expect(paidInFull.totalInterest, 0.0);
  });

  testWidgets(
      'MainShellScreen exposes Page 7 (Calculator) via desktop side rail and collapsible mobile hamburger menu, including \$800 processing fee and \$750 tag & title fee live',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    CalendarService.instance.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();

    const storeChannel = MethodChannel('com.prestonmotor.guest_scout/store');
    final persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        return true;
      },
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    // 1. On mobile, open collapsible hamburger menu and navigate to Calculator
    await tester.tap(find.byKey(const ValueKey('mobile_hamburger_menu_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drawer_nav_calculator')));
    await tester.pumpAndSettle();

    expect(find.byType(CalculatorScreen), findsOneWidget);
    expect(find.text('Monthly Payment Calculator'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('calculator_included_fees_banner')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_processing_fee_value')),
          )
          .data,
      '+\$800.00',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_tag_title_fee_value')),
          )
          .data,
      '+\$750.00',
    );

    // 2. Enter $40,000 vehicle price, $5,000 down payment, 6.0% APR, 60 months in Maryland (6.00% default)
    await tester.enterText(
      find.byKey(const ValueKey('calculator_vehicle_price_input')),
      '40000',
    );
    await tester.enterText(
      find.byKey(const ValueKey('calculator_down_payment_input')),
      '5000',
    );
    await tester.enterText(
      find.byKey(const ValueKey('calculator_apr_input')),
      '6',
    );
    await tester.enterText(
      find.byKey(const ValueKey('calculator_term_input')),
      '60',
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_tax_amount_value')),
          )
          .data,
      '+\$2,448.00',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_amount_financed_value')),
          )
          .data,
      '\$38,998.00',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_monthly_payment_value')),
          )
          .data,
      '\$753.94',
    );

    // 3. Switch US state to California (CA — 7.25%) via US State dropdown -> tax becomes $2,958.00 and monthly payment updates
    final stateDropdown =
        find.byKey(const ValueKey('calculator_state_dropdown'));
    await tester.ensureVisible(stateDropdown);
    await tester.pumpAndSettle();
    await tester.tap(stateDropdown);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('California (CA) — 7.25%'),
      -200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('California (CA) — 7.25%').last);
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_tax_amount_value')),
          )
          .data,
      '+\$2,958.00',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_amount_financed_value')),
          )
          .data,
      '\$39,508.00',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_monthly_payment_value')),
          )
          .data,
      '\$763.80',
    );

    // 4. Switch to 72-month term chip -> monthly payment lowers cleanly
    final chip72 = find.byKey(const ValueKey('calculator_term_chip_72'));
    await tester.ensureVisible(chip72);
    await tester.pumpAndSettle();
    await tester.tap(chip72);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_monthly_payment_value')),
          )
          .data,
      '\$654.76',
    );

    // 5. Switch to desktop layout (1280x900): side panel rail exposes Calculator and supports collapsible toggle
    tester.view.physicalSize = const Size(1280, 900);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tablet_desktop_side_rail')),
        matching: find.text('Calculator'),
      ),
      findsOneWidget,
    );
    final collapseBtn =
        find.byKey(const ValueKey('desktop_rail_collapse_button'));
    expect(collapseBtn, findsOneWidget);
    await tester.tap(collapseBtn);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<NavigationRail>(
            find.byKey(const ValueKey('tablet_desktop_side_rail')),
          )
          .extended,
      isFalse,
    );

    await tester.pump(const Duration(seconds: 1));
    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });

  testWidgets(
      'Calculator allows editing a US State tax rate inline or via dialog, persists across restarts, and supports restoring default rate',
      (WidgetTester tester) async {
    LocalScoutEngine.resetForTest();
    CalendarService.instance.resetForTest();
    GoogleDriveSyncService.instance.resetForTest();

    const storeChannel = MethodChannel('com.prestonmotor.scout/launcher_widget');
    String persistedStore = jsonEncode({
      'guests': [],
      'matches': [],
      'settings': {'calendarPromptDismissed': true},
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storeChannel,
      (call) async {
        if (call.method == 'readLocalStore') return persistedStore;
        if (call.method == 'writeLocalStore') {
          final args = call.arguments as Map?;
          if (args != null && args['storeJson'] is String) {
            persistedStore = args['storeJson'] as String;
          }
          return true;
        }
        return true;
      },
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const PrestonGuestScoutApp());
    await tester.pumpAndSettle();

    // Open Page 7 (Calculator)
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('tablet_desktop_side_rail')),
        matching: find.text('Calculator'),
      ),
    );
    await tester.pumpAndSettle();

    // Set $40,000 price, $5,000 down, 6% APR, 60 months in Maryland (default 6.00% on $40,800 -> $2,448.00 tax)
    await tester.enterText(
      find.byKey(const ValueKey('calculator_vehicle_price_input')),
      '40000',
    );
    await tester.enterText(
      find.byKey(const ValueKey('calculator_down_payment_input')),
      '5000',
    );
    await tester.enterText(
      find.byKey(const ValueKey('calculator_apr_input')),
      '6',
    );
    await tester.enterText(
      find.byKey(const ValueKey('calculator_term_input')),
      '60',
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_processing_fee_value')),
          )
          .data,
      '+\$800.00',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_tag_title_fee_value')),
          )
          .data,
      '+\$750.00',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_tax_amount_value')),
          )
          .data,
      '+\$2,448.00',
    );
    expect(
      find.byKey(const ValueKey('calculator_reset_state_tax_button')),
      findsNothing,
    );

    // 1. Edit Maryland's tax rate inline from 6.00% to 6.50% -> tax on $40,800 becomes +$2,652.00 (+$750 tag/title = $39,202 financed) and persists
    final inlineTaxInput =
        find.byKey(const ValueKey('calculator_state_tax_rate_input'));
    expect(inlineTaxInput, findsOneWidget);
    await tester.enterText(inlineTaxInput, '6.5');
    await tester.pumpAndSettle();

    expect(
      PaymentCalculatorService.stateByCode('MD').vehicleTaxRatePercent,
      6.5,
    );
    expect(PaymentCalculatorService.stateByCode('MD').isCustomRate, isTrue);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_tax_amount_value')),
          )
          .data,
      '+\$2,652.00',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_amount_financed_value')),
          )
          .data,
      '\$39,202.00',
    );
    expect(
      find.byKey(const ValueKey('calculator_reset_state_tax_button')),
      findsOneWidget,
    );

    // 2. Switch to Delaware (4.25% on $40,800 -> +$1,734.00) and back to Maryland -> MD remembers its edited 6.50% rate
    await tester.tap(find.byKey(const ValueKey('calculator_quick_state_DE')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_tax_amount_value')),
          )
          .data,
      '+\$1,734.00',
    );

    await tester.tap(find.byKey(const ValueKey('calculator_quick_state_MD')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_tax_amount_value')),
          )
          .data,
      '+\$2,652.00',
    );

    // 3. Open "Edit State Tax Rate" dialog, pick Pennsylvania (PA), edit rate to 8.00%, and save
    await tester.tap(
      find.byKey(const ValueKey('calculator_edit_state_tax_button')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('edit_state_tax_dialog')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('edit_state_tax_dialog_dropdown')),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Pennsylvania (PA) — 6.00%'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pennsylvania (PA) — 6.00%').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('edit_state_tax_rate_input')),
      '8.0',
    );
    await tester.tap(
      find.byKey(const ValueKey('save_state_tax_rate_button')),
    );
    await tester.pumpAndSettle();

    expect(
      PaymentCalculatorService.stateByCode('PA').vehicleTaxRatePercent,
      8.0,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_tax_amount_value')),
          )
          .data,
      '+\$3,264.00',
    );

    // Verify persisted store recorded both MD (6.5) and PA (8.0), and survives full app/engine restart
    final savedDecoded = jsonDecode(persistedStore) as Map<String, dynamic>;
    final savedOverrides =
        (savedDecoded['settings'] as Map)['stateTaxRateOverrides'] as Map;
    expect((savedOverrides['MD'] as num).toDouble(), 6.5);
    expect((savedOverrides['PA'] as num).toDouble(), 8.0);

    LocalScoutEngine.resetForTest();
    expect(
      PaymentCalculatorService.stateByCode('PA').vehicleTaxRatePercent,
      6.0,
    );
    await LocalScoutEngine.ensureInitialized();
    expect(
      PaymentCalculatorService.stateByCode('PA').vehicleTaxRatePercent,
      8.0,
    );
    expect(
      PaymentCalculatorService.stateByCode('MD').vehicleTaxRatePercent,
      6.5,
    );

    // 4. Tap "Default (6.00%)" button to restore Pennsylvania's statutory default 6.00% rate
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('calculator_reset_state_tax_button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('calculator_reset_state_tax_button')),
    );
    await tester.pumpAndSettle();

    expect(
      PaymentCalculatorService.stateByCode('PA').vehicleTaxRatePercent,
      6.0,
    );
    expect(PaymentCalculatorService.stateByCode('PA').isCustomRate, isFalse);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('calculator_tax_amount_value')),
          )
          .data,
      '+\$2,448.00',
    );

    await tester.pump(const Duration(seconds: 1));
    GoogleDriveSyncService.instance.resetForTest();
    LocalScoutEngine.cancelSchedulerForTest();
    LocalScoutEngine.resetForTest();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(storeChannel, null);
  });
}





