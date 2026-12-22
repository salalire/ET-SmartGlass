import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:et_smartglass/core/services/api_service.dart';
import 'package:et_smartglass/features/home/screens/home_screen.dart';

class _HealthAdapter implements HttpClientAdapter {
  final int statusCode;
  final Map<String, dynamic> body;

  _HealthAdapter({required this.statusCode, required this.body});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  Widget buildHome({ApiService? apiService}) {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => HomeScreen(apiService: apiService),
        ),
        GoRoute(
          path: '/describe',
          builder: (_, _) => const Scaffold(body: Text('Describe')),
        ),
        GoRoute(
          path: '/ask',
          builder: (_, _) => const Scaffold(body: Text('Ask')),
        ),
        GoRoute(
          path: '/read',
          builder: (_, _) => const Scaffold(body: Text('Read')),
        ),
        GoRoute(
          path: '/navigation',
          builder: (_, _) => const Scaffold(body: Text('Navigate')),
        ),
        GoRoute(
          path: '/camera',
          builder: (_, _) => const Scaffold(body: Text('Camera')),
        ),
        GoRoute(
          path: '/bluetooth',
          builder: (_, _) => const Scaffold(body: Text('Bluetooth')),
        ),
        GoRoute(
          path: '/settings',
          builder: (_, _) => const Scaffold(body: Text('Settings')),
        ),
      ],
    );
    return MaterialApp.router(routerConfig: router);
  }

  testWidgets('home screen shows all five feature buttons', (tester) async {
    await tester.pumpWidget(buildHome());
    await tester.pumpAndSettle();

    expect(find.text('Describe'), findsOneWidget);
    expect(find.text('Ask'), findsOneWidget);
    expect(find.text('Read'), findsOneWidget);
    expect(find.text('Navigate'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
  });

  testWidgets('app bar shows bluetooth and settings icons', (tester) async {
    await tester.pumpWidget(buildHome());
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.bluetooth), findsOneWidget);
    expect(find.byIcon(Icons.settings), findsOneWidget);
  });

  testWidgets('app bar title is ET-SmartGlass', (tester) async {
    await tester.pumpWidget(buildHome());
    await tester.pumpAndSettle();

    expect(find.text('ET-SmartGlass'), findsOneWidget);
  });

  testWidgets('home screen shows prompt text', (tester) async {
    await tester.pumpWidget(buildHome());
    await tester.pumpAndSettle();

    expect(find.text('What would you like to do?'), findsOneWidget);
  });

  testWidgets('all feature buttons have correct icons', (tester) async {
    await tester.pumpWidget(buildHome());
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.visibility), findsOneWidget);
    expect(find.byIcon(Icons.question_answer), findsOneWidget);
    expect(find.byIcon(Icons.text_fields), findsOneWidget);
    expect(find.byIcon(Icons.navigation), findsOneWidget);
    expect(find.byIcon(Icons.camera_alt), findsOneWidget);
  });

  testWidgets('home screen checks backend health and updates status', (
    tester,
  ) async {
    final mockApi = ApiService(baseUrl: 'http://test.local');
    mockApi.dio.httpClientAdapter = _HealthAdapter(
      statusCode: 200,
      body: {
        'status': 'healthy',
        'application': 'ET-SmartGlass Backend',
        'version': '1.0.0',
      },
    );

    await tester.pumpWidget(buildHome(apiService: mockApi));
    await tester.pumpAndSettle();

    expect(find.text('Backend status not checked yet.'), findsOneWidget);
    await tester.tap(find.text('Check Connection'));
    await tester.pumpAndSettle();

    expect(
      find.text('Connected: ET-SmartGlass Backend (v1.0.0)'),
      findsOneWidget,
    );
  });

  testWidgets(
    'home screen does not overflow on compact screen with large text scale',
    (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: buildHome(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
