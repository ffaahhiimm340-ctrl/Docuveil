import 'package:go_router/go_router.dart';

import 'data/pin_lock.dart';
import 'screens/add_flow.dart';
import 'screens/alerts_screen.dart';
import 'screens/audit_screen.dart';
import 'screens/changed_screen.dart';
import 'screens/backup_screen.dart';
import 'screens/check_file_screen.dart';
import 'data/library.dart';
import 'screens/failsafe_screen.dart';
import 'screens/folder_activity_screen.dart';
import 'screens/library_screen.dart';
import 'screens/devices_screen.dart';
import 'screens/home_screen.dart';
import 'screens/locations_screen.dart';
import 'screens/onboarding/set_lock_screen.dart';
import 'screens/onboarding/unlock_screen.dart';
import 'screens/onboarding/welcome_screen.dart';
import 'screens/paper_detail_screen.dart';
import 'screens/papers_screen.dart';
import 'screens/renewals_screen.dart';
import 'screens/safety_screen.dart';
import 'screens/scan_code_screen.dart';
import 'screens/search_screen.dart';
import 'screens/settings_screen.dart';
import 'widgets/shell.dart';

/// Every page in the design maps to one route here.
final GoRouter appRouter = GoRouter(
  initialLocation: PinLock.isSet ? '/unlock' : '/welcome',
  redirect: (_, state) =>
      PinLock.isSet && !PinLock.unlocked && !const {'/unlock', '/erase'}.contains(state.uri.path)
      ? '/unlock'
      : null,
  routes: [
    // Before the vault is open: no navigation bars.
    GoRoute(path: '/welcome', builder: (_, _) => const WelcomeScreen()),
    GoRoute(path: '/setup-lock', builder: (_, _) => const SetLockScreen()),
    GoRoute(path: '/unlock', builder: (_, _) => const UnlockScreen()),
    GoRoute(path: '/erase', builder: (_, _) => const EraseScreen()),

    // After unlock: side bar on wide windows, bottom bar on phones.
    ShellRoute(
      builder: (context, state, child) =>
          AppShell(location: state.uri.path, child: child),
      routes: [
        GoRoute(path: '/', builder: (_, _) => const HomeScreen()),
        GoRoute(path: '/papers', builder: (_, _) => const PapersScreen()),
        GoRoute(
          path: '/papers/:id',
          builder: (_, s) =>
              PaperDetailScreen(paperId: s.pathParameters['id']!),
        ),
        GoRoute(
          path: '/papers/:id/changed',
          builder: (_, s) => ChangedScreen(paperId: s.pathParameters['id']!),
        ),
        GoRoute(path: '/add', builder: (_, _) => const AddSourceScreen()),
        GoRoute(path: '/add/check', builder: (_, _) => const AddCheckScreen()),
        GoRoute(path: '/add/saved', builder: (_, _) => const AddSavedScreen()),
        GoRoute(
          path: '/check-file',
          builder: (_, _) => const CheckFileScreen(),
        ),
        GoRoute(path: '/audit', builder: (_, _) => const AuditScreen()),
        GoRoute(path: '/audit/fix', builder: (_, _) => const FixStepsScreen()),
        GoRoute(path: '/alerts', builder: (_, _) => const AlertsScreen()),
        GoRoute(path: '/locations', builder: (_, _) => const LocationsScreen()),
        GoRoute(path: '/devices', builder: (_, _) => const DevicesScreen()),
        GoRoute(path: '/activity', builder: (_, _) => const FolderActivityScreen()),
        GoRoute(path: '/library', builder: (_, _) => const LibraryScreen()),
        GoRoute(
          path: '/library/folder',
          builder: (_, state) {
            final cat = LibCat.byId(state.extra as String?);
            return cat == null ? const LibraryScreen() : LibraryFolderScreen(cat: cat);
          },
        ),
        GoRoute(path: '/settings/failsafe', builder: (_, _) => const FailsafeScreen()),
        GoRoute(
          path: '/activity/folder',
          builder: (_, state) => state.extra is String
              ? FolderDetailScreen(folder: state.extra as String)
              : const FolderActivityScreen(),
        ),
        GoRoute(path: '/settings/backup', builder: (_, _) => const BackupScreen()),
        GoRoute(path: '/devices/pair', builder: (_, _) => const PairScreen()),
        GoRoute(path: '/devices/scan', builder: (_, _) => const ScanCodeScreen()),
        GoRoute(path: '/search', builder: (_, _) => const SearchScreen()),
        GoRoute(path: '/renewals', builder: (_, _) => const RenewalsScreen()),
        GoRoute(path: '/safety', builder: (_, _) => const SafetyScreen()),
        GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
        GoRoute(
          path: '/settings/places',
          builder: (_, _) => const WatchedPlacesScreen(),
        ),
        GoRoute(path: '/help', builder: (_, _) => const HelpScreen()),
      ],
    ),
  ],
);
