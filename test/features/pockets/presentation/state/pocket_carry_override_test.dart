import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';

PocketEnvelope pocket({String id = 'food', int? override = 3000}) =>
    PocketEnvelope.fromJson({
      'id': id,
      'name': '食料品 🥕',
      'currency': 'EUR',
      'budget_amount_cents': 10000,
      'spent_cents': -500,
      'rollover_group_id': 'shared-lineage',
      'rollover_enabled': true,
      'opening_rollover_cents': 1000,
      'carry_override_cents': override,
      'automatic_incoming_cents': 5000,
      'rollover_from_previous_cents': override == null ? 5000 : override - 1000,
      'available_budget_cents': override == null ? 16000 : 10000 + override,
      'remaining_cents': override == null ? 16500 : 10500 + override,
      'last_updated': '2026-10-01T00:00:00.000',
    });

PocketsState stateWith(List<PocketEnvelope> pockets) =>
    PocketsState.initial().copyWith(
      isLoading: false,
      currency: 'EUR',
      periodMonth: DateTime(2026, 10),
      budgetId: 'budget',
      serverRevision: 7,
      totalBudget: 200,
      savedTotalBudget: 200,
      saved: pockets,
      editing: pockets.map((value) => value.copyWith()).toList(),
    );

Map<String, dynamic> payloadFor(List<PocketEnvelope> pockets,
        {PocketsState? rollback}) =>
    buildPocketsMonthMutationPayload(
      userId: 'actor',
      scopeType: PocketsScopeType.personal,
      householdId: null,
      periodMonth: '2026-10-01',
      currency: 'EUR',
      budgetId: 'budget',
      totalBudgetCents: 20000,
      pockets: pockets,
      envelopeCategories: const {},
      rollbackState: rollback,
    );

void main() {
  group('Pocket carry model contract', () {
    for (final override in <int?>[null, 0, -2500, 9007199254740000]) {
      test('hydrates, clones and caches signed override $override', () {
        final original = pocket(override: override);
        for (final value in [
          original,
          original.copyWith(spent: -10, budgetAmountCents: 20000),
          PocketEnvelope.fromJson(original.toJson()),
        ]) {
          expect(value.carryOverrideCents, override);
          expect(value.automaticIncomingCents, 5000);
        }
        expect(original.toJson().containsKey('carry_override_cents'), isTrue);
      });
    }

    test('explicit constructor supports UI-owned effective incoming math', () {
      final value = PocketEnvelope(
        id: 'ui',
        name: '食料品',
        budgetAmountCents: 10000,
        spent: -5,
        currency: 'EUR',
        rolloverEnabled: true,
        openingRolloverCents: 1000,
        carryOverrideCents: 0,
        automaticIncomingCents: 5000,
        rolloverFromPreviousCents: -1000,
        availableBudgetCents: 10000,
        lastUpdated: DateTime(2026, 10),
      );
      expect(value.remainingCents, 10500);
      expect((payloadFor([value])['pockets'] as List).single,
          containsPair('carryOverrideCents', 0));
    });

    test('copyWith can explicitly reset without losing automatic source', () {
      final reset = pocket().copyWith(clearCarryOverride: true);
      expect(reset.carryOverrideCents, isNull);
      expect(reset.automaticIncomingCents, 5000);
      expect(reset.toJson(), containsPair('carry_override_cents', null));
    });

    test('nullable backend field presence retains capability without raw carry',
        () {
      final value = PocketEnvelope.fromJson({
        'id': 'capable',
        'name': 'Capable',
        'carry_override_cents': null,
      });
      expect(value.automaticIncomingCents, isNull);
      expect(value.toJson(), containsPair('carry_override_cents', null));
    });

    test('legacy and unhydrated models never emit an override reset', () {
      final legacy = PocketEnvelope.fromJson({'id': 'old', 'name': 'Legacy'});
      final unhydrated = PocketEnvelope(
        id: 'new',
        name: 'New',
        budgetAmountCents: 10000,
        spent: 0,
        currency: 'EUR',
        lastUpdated: DateTime(2026, 10),
      );
      for (final value in [legacy, unhydrated]) {
        final restored = PocketEnvelope.fromJson(value.copyWith().toJson());
        expect(restored.automaticIncomingCents, isNull);
        expect(restored.toJson().containsKey('carry_override_cents'), isFalse);
        expect(
            ((payloadFor([restored])['pockets'] as List).single as Map)
                .containsKey('carryOverrideCents'),
            isFalse);
      }
    });
  });

  group('Pocket carry provider contract', () {
    test('cache and rollback snapshots retain both draft and baseline', () {
      final baseline = stateWith([pocket()]);
      final draft = baseline.copyWith(editing: [pocket(override: null)]);
      expect(draft.hasChanges, isTrue);
      final restored = PocketsState.fromCacheJson(draft.toCacheJson());
      expect(restored.saved.single.carryOverrideCents, 3000);
      expect(restored.editing.single.carryOverrideCents, isNull);
      expect(restored.editing.single.automaticIncomingCents, 5000);
      final payload = payloadFor(draft.editing, rollback: baseline);
      expect((payload['pockets'] as List).single,
          containsPair('carryOverrideCents', null));
      final rollback = PocketsState.fromCacheJson(
          Map<String, dynamic>.from(payload['rollbackState'] as Map));
      expect(rollback.saved.single.toJson(), baseline.saved.single.toJson());
    });

    test('override-only edits are dirty but automatic read refresh is not', () {
      final original = pocket();
      expect(
          stateWith([original]).copyWith(editing: [
            original.copyWith(carryOverrideCents: 0),
          ]).hasChanges,
          isTrue);
      expect(
          stateWith([original]).copyWith(editing: [
            original.copyWith(automaticIncomingCents: 9000),
          ]).hasChanges,
          isFalse);
    });

    for (final change in <Map<String, Object?>>[
      {},
      {'carryOverrideCents': null},
      {'carryOverrideCents': 0},
      {'carryOverrideCents': -2000},
    ]) {
      test('review rebase respects absent/null/signed intent $change', () {
        final current =
            stateWith([pocket(), pocket(id: 'sibling', override: 8000)]);
        final draft = buildPocketReviewDraft(
          current: current,
          rawPockets: [
            {
              'id': 'food',
              'name': '食料品 🥕',
              'currency': 'EUR',
              'budgetAmountCents': 10000,
              ...change,
            }
          ],
          deletedPocketIds: const [],
          replaceCategories: false,
          replaceMissingPockets: false,
          householdId: null,
        );
        final value = draft.pockets.first;
        final expected = change.containsKey('carryOverrideCents')
            ? change['carryOverrideCents'] as int?
            : 3000;
        expect(value.carryOverrideCents, expected);
        expect(value.automaticIncomingCents, 5000);
        expect(value.inheritedCarryCents, 5000);
        expect(value.effectiveCarryCents, expected ?? 6000);
        expect(value.availableBudgetCents, 10000 + (expected ?? 6000));
        expect(value.remainingCents, 10500 + (expected ?? 6000));
        expect(draft.pockets.last.carryOverrideCents, 8000);
      });
    }

    test('new month/sibling with same lineage does not inherit override', () {
      final current = stateWith([pocket()]);
      final draft = buildPocketReviewDraft(
        current: current,
        rawPockets: [
          {
            'id': 'new-month',
            'name': '食料品 🥕',
            'currency': 'EUR',
            'budgetAmountCents': 10000,
            'rolloverGroupId': 'shared-lineage',
            'rolloverEnabled': true,
          }
        ],
        deletedPocketIds: const [],
        replaceCategories: false,
        replaceMissingPockets: false,
        householdId: null,
      );
      expect(draft.pockets.first.carryOverrideCents, isNull);
      expect(draft.pockets.first.automaticIncomingCents, isNull);
      expect(
          ((payloadFor(draft.pockets)['pockets'] as List).first as Map)
              .containsKey('carryOverrideCents'),
          isFalse);
      expect(draft.pockets.last.carryOverrideCents, 3000);
    });

    test('durable rollback preserves carry and refuses a superseded payload',
        () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final baseline = stateWith([pocket()]);
      final payload = payloadFor([pocket(override: 0)], rollback: baseline);
      await database.enqueueMutation(
        clientMutationId: 'carry',
        entityType: 'pockets_month',
        entityId: 'month',
        operation: 'save_pockets_month',
        payload: payload,
      );
      final mutation = (await database.getOutboxMutations()).single;
      final stored = jsonDecode(mutation.payloadJson) as Map;
      expect((stored['pockets'] as List).single,
          containsPair('carryOverrideCents', 0));
      expect(
          PocketsState.fromCacheJson(
                  Map<String, dynamic>.from(stored['rollbackState'] as Map))
              .saved
              .single
              .carryOverrideCents,
          3000);
      await database.enqueueMutation(
        clientMutationId: 'carry',
        entityType: 'pockets_month',
        entityId: 'month',
        operation: 'save_pockets_month',
        payload: payloadFor([pocket(override: -2000)], rollback: baseline),
      );
      expect(
          await database.markMutationCancelledIfPayloadMatches(
            clientMutationId: 'carry',
            expectedPayloadJson: mutation.payloadJson,
            error: 'older rejection',
          ),
          isFalse);
      expect(
          ((jsonDecode((await database.getOutboxMutations()).single.payloadJson)
                  as Map)['pockets'] as List)
              .single,
          containsPair('carryOverrideCents', -2000));
    });
  });

  for (final enabled in [false, true]) {
    test('signed net refunds increase remaining, rollover enabled=$enabled',
        () {
      final result = calculatePocketRolloverBreakdownCents(
        baseBudgetCents: 10000,
        incomingRolloverCents: 2000,
        openingRolloverCents: 1000,
        spentCents: -500,
        rolloverEnabled: enabled,
        rolloverNegative: false,
        rolloverCapCents: null,
      );
      expect(result.spentCents, -500);
      expect(result.remainingCents, enabled ? 13500 : 10500);
      expect(result.carryToNextPeriodCents, enabled ? 13500 : 0);
    });
  }
}
