import 'package:finance_data/finance_data.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/accounts/accounts_screen.dart';
import '../features/ai/ai_screen.dart';
import '../features/ai/proposals_screen.dart';
import '../features/budgets/budgets_screen.dart';
import '../features/categories/categories_screen.dart';
import '../features/categories/rules_screen.dart';
import '../features/categories/sort_screen.dart';
import '../features/entry/add_entry_screen.dart';
import '../features/goals/goal_detail_screen.dart';
import '../features/goals/goal_editor_screen.dart';
import '../features/goals/goal_numbers_screen.dart';
import '../features/goals/goals_screen.dart';
import '../features/home/home_screen.dart';
import '../features/import/import_screen.dart';
import '../features/inbox/inbox_screen.dart';
import '../features/lock/lock_controller.dart';
import '../features/lock/lock_screen.dart';
import '../features/shell/app_shell.dart';
import '../features/sms/sms_screen.dart';
import '../features/style_sheet/style_sheet_screen.dart';
import '../features/transactions/transactions_screen.dart';
import 'splash_screen.dart';

/// Routes. While the app is locked, every route redirects to the lock
/// screens, so nothing behind the lock can render.
final routerProvider = Provider<GoRouter>((ref) {
  final lockStatus = ValueNotifier<LockStatus>(
    ref.read(lockControllerProvider),
  );
  ref
    ..listen(lockControllerProvider, (_, next) => lockStatus.value = next)
    ..onDispose(lockStatus.dispose);

  final router = GoRouter(
    initialLocation: '/',
    refreshListenable: lockStatus,
    redirect: (context, state) {
      final path = state.matchedLocation;
      return switch (lockStatus.value) {
        LockStatus.checking => path == '/splash' ? null : '/splash',
        LockStatus.needsSetup => path == '/setup' ? null : '/setup',
        LockStatus.locked => path == '/unlock' ? null : '/unlock',
        LockStatus.unlocked =>
          const {'/splash', '/setup', '/unlock'}.contains(path) ? '/' : null,
      };
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/setup', builder: (_, _) => const PinSetupScreen()),
      GoRoute(path: '/unlock', builder: (_, _) => const UnlockScreen()),
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: '/', builder: (_, _) => const HomeScreen())],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/records',
                builder: (_, _) => const TransactionsScreen(title: 'Records'),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/budgets',
                builder: (_, _) => const BudgetsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/accounts',
                builder: (_, _) => const AccountsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(path: '/goals', builder: (_, _) => const GoalsScreen()),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/add',
        builder: (_, state) => AddEntryScreen(
          kind: switch (state.uri.queryParameters['kind']) {
            'income' => EntryKind.income,
            'transfer' => EntryKind.transfer,
            _ => EntryKind.expense,
          },
        ),
      ),
      GoRoute(path: '/import', builder: (_, _) => const ImportScreen()),
      GoRoute(path: '/inbox', builder: (_, _) => const InboxScreen()),
      GoRoute(path: '/sms', builder: (_, _) => const SmsScreen()),
      GoRoute(path: '/ai', builder: (_, _) => const AiScreen()),
      GoRoute(
        path: '/ai/proposals',
        builder: (_, _) => const ProposalsScreen(),
      ),
      GoRoute(
        path: '/transactions',
        builder: (_, state) => TransactionsScreen(
          key: ValueKey(state.uri.query),
          initial: TransactionsScreen.filterFrom(state.uri.queryParameters),
        ),
      ),
      GoRoute(path: '/categories', builder: (_, _) => const CategoriesScreen()),
      GoRoute(path: '/goals/new', builder: (_, _) => const GoalEditorScreen()),
      GoRoute(
        path: '/goals/numbers',
        builder: (_, _) => const GoalNumbersScreen(),
      ),
      GoRoute(
        path: '/goals/:id',
        builder: (_, state) => GoalDetailScreen(
          id: state.pathParameters['id']!,
          openWhatIf: state.uri.queryParameters['whatif'] == '1',
        ),
      ),
      GoRoute(
        path: '/goals/:id/edit',
        builder: (_, state) => GoalEditorScreen(id: state.pathParameters['id']),
      ),
      GoRoute(path: '/sort', builder: (_, _) => const SortScreen()),
      GoRoute(path: '/rules', builder: (_, _) => const RulesScreen()),
      GoRoute(
        path: '/style-sheet',
        builder: (_, _) => const StyleSheetScreen(),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
