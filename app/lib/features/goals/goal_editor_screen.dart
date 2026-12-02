import 'dart:async';

import 'package:finance_core/finance_core.dart';
import 'package:finance_data/finance_data.dart';
import 'package:finance_ui_kit/finance_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../common/format.dart';
import 'goal_providers.dart';
import 'goal_visuals.dart';

/// Adds a goal, or edits one when [id] is given. Shows whether it fits as
/// you type.
class GoalEditorScreen extends ConsumerStatefulWidget {
  const GoalEditorScreen({super.key, this.id});

  final String? id;

  @override
  ConsumerState<GoalEditorScreen> createState() => _GoalEditorScreenState();
}

class _GoalEditorScreenState extends ConsumerState<GoalEditorScreen> {
  final _name = TextEditingController();
  final _target = TextEditingController();
  final _saved = TextEditingController();
  final _note = TextEditingController();
  GoalKind _kind = GoalKind.purchase;
  int _priority = 2;
  LocalDate? _deadline;
  bool _loaded = false;
  bool _saving = false;

  bool get _editing => widget.id != null;

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    _saved.dispose();
    _note.dispose();
    super.dispose();
  }

  void _load(Goal g) {
    _loaded = true;
    _name.text = g.name;
    _target.text = formatInr(
      Paise(g.targetPaise),
      symbol: false,
      paise: PaiseDisplay.whenNonZero,
    );
    _note.text = g.note ?? '';
    _kind = g.kind;
    _priority = g.priority;
    _deadline = g.deadline;
  }

  Paise? get _targetValue {
    final p = Paise.tryParse(_target.text);
    return p == null || p <= Paise.zero ? null : p;
  }

  Paise get _savedValue {
    final p = Paise.tryParse(_saved.text);
    return p == null || p.isNegative ? Paise.zero : p;
  }

  GoalInput? _draft(GoalsView view) {
    final target = _targetValue;
    final deadline = _deadline;
    if (target == null || deadline == null) return null;
    final existing = widget.id == null ? null : view.goals[widget.id];
    return GoalInput(
      id: widget.id ?? '_new',
      name: _name.text,
      target: target,
      saved: existing == null ? _savedValue : Paise(existing.savedPaise),
      deadline: deadline,
      priority: _priority,
      status: existing?.status ?? GoalStatus.active,
      createdOn: existing == null
          ? view.today
          : LocalDate.ofInstant(existing.createdAt),
    );
  }

  Future<void> _pickDate(LocalDate today) async {
    final initial = _deadline ?? addMonths(today, 12);
    final picked = await showDatePicker(
      context: context,
      useRootNavigator: true,
      helpText: 'Ready by',
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: DateTime(today.year, today.month, today.day),
      lastDate: DateTime(today.year + 40),
    );
    if (picked != null) {
      setState(
        () => _deadline = LocalDate(picked.year, picked.month, picked.day),
      );
    }
  }

  Future<void> _save(GoalsView view) async {
    final draft = _draft(view);
    if (draft == null || _name.text.trim().isEmpty) return;
    setState(() => _saving = true);
    final router = GoRouter.of(context);
    final repo = await ref.read(goalsRepositoryProvider.future);
    final a = view.assess(draft);
    if (!_editing) {
      final id = await repo.create(
        name: _name.text,
        target: draft.target,
        deadline: draft.deadline,
        kind: _kind,
        priority: _priority,
        note: _note.text,
        alreadySaved: _savedValue,
        plan: view.draftFor(a, PlanReason.created),
      );
      unawaited(router.pushReplacement('/goals/$id'));
      return;
    }
    final old = view.goals[widget.id]!;
    final replan =
        old.targetPaise != draft.target.value ||
        old.deadline != draft.deadline ||
        old.priority != _priority;
    await repo.update(
      widget.id!,
      name: _name.text,
      target: draft.target,
      deadline: draft.deadline,
      kind: _kind,
      priority: _priority,
      note: _note.text,
      clearNote: _note.text.trim().isEmpty,
      plan: replan && old.status == GoalStatus.active
          ? view.draftFor(a, PlanReason.edited)
          : null,
    );
    router.pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final view = ref.watch(goalsViewProvider);
    if (view == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_editing && !_loaded) {
      final g = view.goals[widget.id];
      if (g != null) _load(g);
    }
    final draft = _draft(view);
    final preview = draft == null ? null : view.assess(draft);
    final ready = draft != null && _name.text.trim().isNotEmpty && !_saving;
    return Scaffold(
      appBar: AppBar(title: Text(_editing ? 'Edit goal' : 'New goal')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.screen,
          Space.s,
          Space.screen,
          Space.xxl,
        ),
        children: [
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'What are you saving for?',
              hintText: 'A scooter, a trip, an emergency fund',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: Space.m),
          Wrap(
            spacing: Space.s,
            runSpacing: Space.s,
            children: [
              for (final k in GoalKind.values)
                ChoiceChip(
                  avatar: Icon(goalKindIcon(k), size: 18),
                  label: Text(goalKindLabel(k)),
                  selected: _kind == k,
                  onSelected: (_) => setState(() => _kind = k),
                ),
            ],
          ),
          const SizedBox(height: Space.m),
          TextField(
            controller: _target,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]')),
            ],
            decoration: const InputDecoration(
              labelText: 'How much',
              prefixText: '₹ ',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: Space.m),
          OutlinedButton.icon(
            icon: const Icon(Icons.event_outlined),
            label: Text(
              _deadline == null
                  ? 'Pick when you need it'
                  : 'Ready by ${formatShortDate(_deadline!)}',
            ),
            onPressed: () => _pickDate(view.today),
          ),
          if (!_editing) ...[
            const SizedBox(height: Space.m),
            TextField(
              controller: _saved,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]')),
              ],
              decoration: const InputDecoration(
                labelText: 'Already set aside for it (optional)',
                prefixText: '₹ ',
                helperText:
                    'Only money you have kept for this goal, not your whole '
                    'balance.',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
          const SizedBox(height: Space.l),
          Text('Priority', style: theme.titleSmall),
          const SizedBox(height: Space.xs),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('High')),
              ButtonSegment(value: 2, label: Text('Medium')),
              ButtonSegment(value: 3, label: Text('Low')),
            ],
            selected: {_priority},
            onSelectionChanged: (s) => setState(() => _priority = s.first),
          ),
          const SizedBox(height: Space.xs),
          Text(
            'Higher-priority goals get room first when there isn\'t enough '
            'for all of them.',
            style: theme.bodySmall,
          ),
          const SizedBox(height: Space.m),
          TextField(
            controller: _note,
            decoration: const InputDecoration(labelText: 'Note (optional)'),
          ),
          const SizedBox(height: Space.l),
          if (preview != null)
            AppCard(
              soft: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FeasibilityChip(preview.feasibility),
                  const SizedBox(height: Space.xs),
                  Text(
                    preview.monthsLeft == 0
                        ? 'Pick a date that hasn\'t passed.'
                        : view.profile.capacity == null
                        ? 'Needs ${inr(preview.required)} a month. Enter your '
                              'income to see whether that fits.'
                        : 'Needs ${inr(preview.required)} a month for '
                              '${monthsText(preview.monthsLeft)}; '
                              '${inr(preview.allocated)} is free for it.',
                    style: theme.bodyMedium,
                  ),
                ],
              ),
            ),
          const SizedBox(height: Space.l),
          PillButton(
            label: _editing ? 'Save changes' : 'Add goal',
            expand: true,
            onPressed: ready ? () => _save(view) : null,
          ),
        ],
      ),
    );
  }
}
