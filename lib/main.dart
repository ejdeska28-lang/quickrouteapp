import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import 'core/app_config.dart';
import 'core/trip_state.dart';
import 'screens/app_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SemanticsBinding.instance.ensureSemantics();
  await dotenv.load(fileName: '.env');
  runApp(const QuickRouteApp());
}

class QuickRouteApp extends StatefulWidget {
  const QuickRouteApp({super.key});

  @override
  State<QuickRouteApp> createState() => _QuickRouteAppState();
}

class _QuickRouteAppState extends State<QuickRouteApp> {
  final QuickRouteState _tripState = QuickRouteState();

  @override
  void dispose() {
    _tripState.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const maroon = Color(AppConfig.primaryColor);
    const red = Color(AppConfig.secondaryColor);
    const cream = Color(AppConfig.creamColor);
    const darkText = Color(AppConfig.darkTextColor);
    const mutedText = Color(AppConfig.mutedTextColor);
    const sand = Color(AppConfig.borderColor);

    return QuickRouteScope(
      notifier: _tripState,
      child: AnimatedBuilder(
        animation: _tripState,
        builder: (context, _) => MaterialApp(
          title: 'QuickRoute',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: maroon,
              primary: maroon,
              secondary: red,
              surface: const Color(AppConfig.ivoryColor),
              tertiary: const Color(AppConfig.accentColor),
              outline: sand,
              contrastLevel: _tripState.highContrast ? 1 : 0,
            ),
            useMaterial3: true,
            scaffoldBackgroundColor: cream,
            dividerColor: sand,
            textTheme: const TextTheme(
              headlineLarge: TextStyle(
                color: darkText,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.8,
              ),
              headlineMedium: TextStyle(
                color: darkText,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
              titleLarge: TextStyle(
                color: darkText,
                fontWeight: FontWeight.w800,
              ),
              titleMedium: TextStyle(
                color: darkText,
                fontWeight: FontWeight.w800,
              ),
              bodyLarge: TextStyle(color: darkText),
              bodyMedium: TextStyle(color: darkText),
              bodySmall: TextStyle(color: mutedText),
            ),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: const Color(AppConfig.ivoryColor),
              labelStyle: const TextStyle(color: mutedText),
              hintStyle: const TextStyle(color: mutedText),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(18),
                borderSide: const BorderSide(color: sand),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(18),
                borderSide: const BorderSide(color: sand),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(18),
                borderSide: const BorderSide(color: maroon, width: 1.5),
              ),
            ),
            cardTheme: CardThemeData(
              color: const Color(AppConfig.ivoryColor),
              elevation: 0,
              margin: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: const BorderSide(color: sand),
              ),
            ),
            filledButtonTheme: FilledButtonThemeData(
              style: FilledButton.styleFrom(
                backgroundColor: red,
                foregroundColor: Colors.white,
                minimumSize: Size.fromHeight(
                  _tripState.largeTouchTargets ? 56 : 52,
                ),
                textStyle: const TextStyle(
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.1,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            outlinedButtonTheme: OutlinedButtonThemeData(
              style: OutlinedButton.styleFrom(
                foregroundColor: maroon,
                minimumSize: Size.fromHeight(
                  _tripState.largeTouchTargets ? 56 : 48,
                ),
                side: const BorderSide(color: sand),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            navigationBarTheme: NavigationBarThemeData(
              height: 72,
              backgroundColor: const Color(AppConfig.ivoryColor),
              indicatorColor: const Color(AppConfig.creamColor),
              labelTextStyle: WidgetStateProperty.resolveWith(
                (states) => TextStyle(
                  color: states.contains(WidgetState.selected)
                      ? maroon
                      : mutedText,
                  fontSize: 12,
                  fontWeight: states.contains(WidgetState.selected)
                      ? FontWeight.w800
                      : FontWeight.w600,
                ),
              ),
            ),
            appBarTheme: const AppBarTheme(
              centerTitle: false,
              backgroundColor: maroon,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
          ),
          builder: (context, child) {
            final scale = switch (_tripState.textSize) {
              '100%' => 1.0,
              '115%' => 1.15,
              '130%' => 1.3,
              '150%' => 1.5,
              _ => null,
            };
            final mediaQuery = MediaQuery.of(context);
            return MediaQuery(
              data: mediaQuery.copyWith(
                textScaler: scale == null
                    ? mediaQuery.textScaler
                    : TextScaler.linear(scale),
              ),
              child: child!,
            );
          },
          home: const QuickRouteAppShell(),
        ),
      ),
    );
  }
}
