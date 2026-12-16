-- A genuine Mobile 5.1.0+280 (schema 14) database: written by the 5.1.0 MonekoDatabase
-- write APIs (git cda780cd) with the request shapes 5.1.0's transaction sheet and
-- edit screen queued, then dumped with sqlite3 .dump. The placeholder ids
-- (a0000000-…, b0000000-…, c0000000-…, d0000000-…, optimistic_17650000000000…)
-- are replaced with live server ids by schema14_upgrade_contract_test.dart.
-- .dump omits the schema version; it is restored at the end.
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE local_transactions (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        contact_id TEXT,
        household_id TEXT,
        scope_key TEXT NOT NULL,
        date TEXT NOT NULL,
        transfer_time TEXT,
        amount_cents INTEGER NOT NULL,
        currency TEXT NOT NULL,
        category TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT,
        local_updated_at TEXT NOT NULL DEFAULT '',
        raw_text TEXT,
        merchant TEXT,
        merchant_id TEXT,
        merchant_domain TEXT,
        merchant_logo_url TEXT,
         merchant_structured_name TEXT,
         category_icon_key TEXT,
        breakdown_json TEXT,
        receipt_image_url TEXT,
        local_receipt_image_path TEXT,
        shared_member_ids_json TEXT,
        split_group_id TEXT,
        parent_recurring_id TEXT,
        scheduled_occurrence_date TEXT,
        recurring_confirmed_at TEXT,
        recurring_confirmation_source TEXT,
        bank_account_id TEXT,
        wallet_id TEXT,
        account_name TEXT,
        account_icon TEXT,
        account_color TEXT,
        type TEXT NOT NULL DEFAULT 'expense',
        analytics_class TEXT,
        analytics_is_final INTEGER NOT NULL DEFAULT 1,
        analytics_spending_multiplier INTEGER,
        analytics_counts_toward_income INTEGER,
        is_recurring INTEGER NOT NULL DEFAULT 0,
        provider_recurring INTEGER NOT NULL DEFAULT 0,
        recurrence_rule_json TEXT,
        client_record_id TEXT,
        client_mutation_id TEXT,
        idempotency_key TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced',
        local_revision INTEGER NOT NULL DEFAULT 0,
        server_revision INTEGER,
        last_error TEXT,
        created_device_id TEXT,
        deleted_at TEXT
      );
INSERT INTO local_transactions VALUES('d0000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-00000000000a',NULL,NULL,'a0000000-0000-4000-8000-00000000000a:personal','2026-12-01',NULL,1234,'EUR','groceries','2026-12-01T09:00:00.000Z',NULL,'2026-12-16T12:45:05.873179Z',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,'expense',NULL,1,NULL,NULL,0,0,NULL,NULL,NULL,NULL,'synced',0,NULL,NULL,NULL,NULL);
INSERT INTO local_transactions VALUES('d0000000-0000-4000-8000-000000000002','a0000000-0000-4000-8000-00000000000a',NULL,NULL,'a0000000-0000-4000-8000-00000000000a:personal','2026-12-02',NULL,5678,'EUR','dining','2026-12-02T09:00:00.000Z',NULL,'2026-12-16T12:45:05.888392Z',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,'expense',NULL,1,NULL,NULL,0,0,NULL,NULL,'mobile:update_transaction_d0000000-0000-4000-8000-000000000002_176500000000011_1',NULL,'local',0,NULL,NULL,NULL,NULL);
INSERT INTO local_transactions VALUES('d0000000-0000-4000-8000-000000000011','a0000000-0000-4000-8000-00000000000a',NULL,'c0000000-0000-4000-8000-00000000000c','household:c0000000-0000-4000-8000-00000000000c','2026-12-01',NULL,2500,'EUR','dining','2026-12-01T09:00:00.000Z',NULL,'2026-12-16T12:45:05.875694Z',NULL,'午饭',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,'expense',NULL,1,NULL,NULL,0,0,NULL,NULL,NULL,NULL,'synced',0,NULL,NULL,NULL,NULL);
INSERT INTO local_transactions VALUES('d0000000-0000-4000-8000-000000000012','b0000000-0000-4000-8000-00000000000b',NULL,'c0000000-0000-4000-8000-00000000000c','household:c0000000-0000-4000-8000-00000000000c','2026-12-02',NULL,4100,'EUR','groceries','2026-12-02T09:00:00.000Z',NULL,'2026-12-16T12:45:05.875866Z',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,'expense',NULL,1,NULL,NULL,0,0,NULL,NULL,NULL,NULL,'synced',0,NULL,NULL,NULL,NULL);
INSERT INTO local_transactions VALUES('d0000000-0000-4000-8000-000000000013','b0000000-0000-4000-8000-00000000000b',NULL,'c0000000-0000-4000-8000-00000000000c','household:c0000000-0000-4000-8000-00000000000c','2026-12-03',NULL,7000,'USD','transport','2026-12-03T09:00:00.000Z',NULL,'2026-12-16T12:45:05.889572Z',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,'expense',NULL,1,NULL,NULL,0,0,NULL,NULL,'mobile:update_transaction_d0000000-0000-4000-8000-000000000013_176500000000012_2',NULL,'local',0,NULL,NULL,NULL,NULL);
INSERT INTO local_transactions VALUES('optimistic_1765000000000001_1','a0000000-0000-4000-8000-00000000000a',NULL,NULL,'a0000000-0000-4000-8000-00000000000a:personal','2026-12-04',NULL,25000,'PHP','groceries','2026-12-04T10:00:00.000Z',NULL,'2026-12-16T12:45:05.885354Z',NULL,'편의점',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,'expense',NULL,1,NULL,NULL,0,0,NULL,'optimistic_1765000000000001_1','mobile:optimistic_1765000000000001_1','mobile:optimistic_1765000000000001_1','local',0,NULL,NULL,NULL,NULL);
INSERT INTO local_transactions VALUES('optimistic_1765000000000002_2','a0000000-0000-4000-8000-00000000000a',NULL,'c0000000-0000-4000-8000-00000000000c','household:c0000000-0000-4000-8000-00000000000c','2026-12-04',NULL,1200000,'KRW','dining','2026-12-04T10:00:00.000Z',NULL,'2026-12-16T12:45:05.886987Z',NULL,'김밥',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,'expense',NULL,1,NULL,NULL,0,0,NULL,'optimistic_1765000000000002_2','mobile:optimistic_1765000000000002_2','mobile:optimistic_1765000000000002_2','local',0,NULL,NULL,NULL,NULL);
CREATE TABLE local_mutation_outbox (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        client_mutation_id TEXT NOT NULL UNIQUE,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        operation TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        attempt_count INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'queued',
        last_error TEXT,
        retry_after TEXT
      , ai_dispatch_started INTEGER NOT NULL DEFAULT 0);
INSERT INTO local_mutation_outbox VALUES(1,'mobile:optimistic_1765000000000001_1','transaction','optimistic_1765000000000001_1','create','{"clientRecordId":"optimistic_1765000000000001_1","clientMutationId":"mobile:optimistic_1765000000000001_1","idempotencyKey":"mobile:optimistic_1765000000000001_1","transaction":{"id":"optimistic_1765000000000001_1","contact_id":null,"user_id":"a0000000-0000-4000-8000-00000000000a","user_name":null,"user_avatar_url":null,"household_id":null,"date":"2026-12-04","amount_cents":25000,"currency":"PHP","category":"groceries","category_icon_key":null,"created_at":"2026-12-04T10:00:00.000Z","updated_at":null,"raw_text":null,"merchant":"편의점","merchant_id":null,"merchant_domain":null,"merchant_logo_url":null,"merchant_structured_name":null,"breakdown":null,"receipt_image_url":null,"localReceiptImagePath":null,"shared_member_ids":null,"split_group_id":null,"parent_recurring_id":null,"scheduled_occurrence_date":null,"recurring_confirmed_at":null,"recurring_confirmation_source":null,"bank_account_id":null,"account_id":null,"account_name":null,"account_icon":null,"account_color":null,"type":"expense","provider_pending":null,"provider_recurring":false,"analytics_class":null,"analytics_is_final":true,"analytics_spending_multiplier":null,"analytics_counts_toward_income":null,"is_recurring":false,"recurrence_rule":null,"client_record_id":"optimistic_1765000000000001_1","client_mutation_id":"mobile:optimistic_1765000000000001_1","idempotency_key":"mobile:optimistic_1765000000000001_1"},"functionName":"save-expense","requestBody":{"clientRecordId":"optimistic_1765000000000001_1","clientMutationId":"mobile:optimistic_1765000000000001_1","idempotencyKey":"mobile:optimistic_1765000000000001_1","userId":"a0000000-0000-4000-8000-00000000000a","amount":250.0,"category":"groceries","categoryAlreadyResolved":true,"currency":"PHP","date":"2026-12-04T00:00:00.000","clientCreatedAt":"2026-12-04T10:00:00.000Z","description":null,"merchant":"편의점","accountId":null}}','2026-12-16T12:45:05.885949Z','2026-12-16T12:45:05.885949Z',0,'queued',NULL,NULL,0);
INSERT INTO local_mutation_outbox VALUES(2,'mobile:optimistic_1765000000000002_2','transaction','optimistic_1765000000000002_2','create','{"clientRecordId":"optimistic_1765000000000002_2","clientMutationId":"mobile:optimistic_1765000000000002_2","idempotencyKey":"mobile:optimistic_1765000000000002_2","transaction":{"id":"optimistic_1765000000000002_2","contact_id":null,"user_id":"a0000000-0000-4000-8000-00000000000a","user_name":null,"user_avatar_url":null,"household_id":"c0000000-0000-4000-8000-00000000000c","date":"2026-12-04","amount_cents":1200000,"currency":"KRW","category":"dining","category_icon_key":null,"created_at":"2026-12-04T10:00:00.000Z","updated_at":null,"raw_text":null,"merchant":"김밥","merchant_id":null,"merchant_domain":null,"merchant_logo_url":null,"merchant_structured_name":null,"breakdown":null,"receipt_image_url":null,"localReceiptImagePath":null,"shared_member_ids":null,"split_group_id":null,"parent_recurring_id":null,"scheduled_occurrence_date":null,"recurring_confirmed_at":null,"recurring_confirmation_source":null,"bank_account_id":null,"account_id":null,"account_name":null,"account_icon":null,"account_color":null,"type":"expense","provider_pending":null,"provider_recurring":false,"analytics_class":null,"analytics_is_final":true,"analytics_spending_multiplier":null,"analytics_counts_toward_income":null,"is_recurring":false,"recurrence_rule":null,"client_record_id":"optimistic_1765000000000002_2","client_mutation_id":"mobile:optimistic_1765000000000002_2","idempotency_key":"mobile:optimistic_1765000000000002_2"},"functionName":"save-expense","requestBody":{"clientRecordId":"optimistic_1765000000000002_2","clientMutationId":"mobile:optimistic_1765000000000002_2","idempotencyKey":"mobile:optimistic_1765000000000002_2","userId":"a0000000-0000-4000-8000-00000000000a","amount":12000.0,"category":"dining","categoryAlreadyResolved":true,"currency":"KRW","date":"2026-12-04T00:00:00.000","clientCreatedAt":"2026-12-04T10:00:00.000Z","description":null,"merchant":"김밥","householdId":"c0000000-0000-4000-8000-00000000000c","isPortfolio":false,"accountId":null}}','2026-12-16T12:45:05.887247Z','2026-12-16T12:45:05.887247Z',0,'queued',NULL,NULL,0);
INSERT INTO local_mutation_outbox VALUES(3,'mobile:update_transaction_d0000000-0000-4000-8000-000000000002_176500000000011_1','transaction','d0000000-0000-4000-8000-000000000002','update_transaction','{"clientRecordId":"d0000000-0000-4000-8000-000000000002","clientMutationId":"mobile:update_transaction_d0000000-0000-4000-8000-000000000002_176500000000011_1","idempotencyKey":"mobile:update_transaction_d0000000-0000-4000-8000-000000000002_176500000000011_1","userId":"a0000000-0000-4000-8000-00000000000a","expenseId":"d0000000-0000-4000-8000-000000000002","updates":{"amount_cents":5678},"originalEntry":{"id":"d0000000-0000-4000-8000-000000000002","contact_id":null,"user_id":"a0000000-0000-4000-8000-00000000000a","user_name":null,"user_avatar_url":null,"household_id":null,"date":"2026-12-02","amount_cents":5000,"currency":"EUR","category":"dining","category_icon_key":null,"created_at":"2026-12-02T09:00:00.000Z","updated_at":null,"raw_text":null,"merchant":null,"merchant_id":null,"merchant_domain":null,"merchant_logo_url":null,"merchant_structured_name":null,"breakdown":null,"receipt_image_url":null,"localReceiptImagePath":null,"shared_member_ids":null,"split_group_id":null,"parent_recurring_id":null,"scheduled_occurrence_date":null,"recurring_confirmed_at":null,"recurring_confirmation_source":null,"bank_account_id":null,"account_id":null,"account_name":null,"account_icon":null,"account_color":null,"type":"expense","provider_pending":null,"provider_recurring":false,"analytics_class":null,"analytics_is_final":true,"analytics_spending_multiplier":null,"analytics_counts_toward_income":null,"is_recurring":false,"recurrence_rule":null,"client_record_id":null,"client_mutation_id":null,"idempotency_key":null}}','2026-12-16T12:45:05.888644Z','2026-12-16T12:45:05.888644Z',0,'queued',NULL,NULL,0);
INSERT INTO local_mutation_outbox VALUES(4,'mobile:update_transaction_d0000000-0000-4000-8000-000000000013_176500000000012_2','transaction','d0000000-0000-4000-8000-000000000013','update_transaction','{"clientRecordId":"d0000000-0000-4000-8000-000000000013","clientMutationId":"mobile:update_transaction_d0000000-0000-4000-8000-000000000013_176500000000012_2","idempotencyKey":"mobile:update_transaction_d0000000-0000-4000-8000-000000000013_176500000000012_2","userId":"a0000000-0000-4000-8000-00000000000a","expenseId":"d0000000-0000-4000-8000-000000000013","updates":{"category":"transport"},"originalEntry":{"id":"d0000000-0000-4000-8000-000000000013","contact_id":null,"user_id":"b0000000-0000-4000-8000-00000000000b","user_name":null,"user_avatar_url":null,"household_id":"c0000000-0000-4000-8000-00000000000c","date":"2026-12-03","amount_cents":7000,"currency":"USD","category":"groceries","category_icon_key":null,"created_at":"2026-12-03T09:00:00.000Z","updated_at":null,"raw_text":null,"merchant":null,"merchant_id":null,"merchant_domain":null,"merchant_logo_url":null,"merchant_structured_name":null,"breakdown":null,"receipt_image_url":null,"localReceiptImagePath":null,"shared_member_ids":null,"split_group_id":null,"parent_recurring_id":null,"scheduled_occurrence_date":null,"recurring_confirmed_at":null,"recurring_confirmation_source":null,"bank_account_id":null,"account_id":null,"account_name":null,"account_icon":null,"account_color":null,"type":"expense","provider_pending":null,"provider_recurring":false,"analytics_class":null,"analytics_is_final":true,"analytics_spending_multiplier":null,"analytics_counts_toward_income":null,"is_recurring":false,"recurrence_rule":null,"client_record_id":null,"client_mutation_id":null,"idempotency_key":null}}','2026-12-16T12:45:05.889798Z','2026-12-16T12:45:05.889798Z',0,'queued',NULL,NULL,0);
INSERT INTO local_mutation_outbox VALUES(5,'mobile:delete_transaction_d0000000-0000-4000-8000-000000000003_176500000000013_3','transaction','d0000000-0000-4000-8000-000000000003','delete_transaction','{"clientRecordId":"d0000000-0000-4000-8000-000000000003","clientMutationId":"mobile:delete_transaction_d0000000-0000-4000-8000-000000000003_176500000000013_3","idempotencyKey":"mobile:delete_transaction_d0000000-0000-4000-8000-000000000003_176500000000013_3","userId":"a0000000-0000-4000-8000-00000000000a","expenseIds":"d0000000-0000-4000-8000-000000000003","originalEntries":[{"id":"d0000000-0000-4000-8000-000000000003","contact_id":null,"user_id":"a0000000-0000-4000-8000-00000000000a","user_name":null,"user_avatar_url":null,"household_id":null,"date":"2026-12-03","amount_cents":900,"currency":"USD","category":"transport","category_icon_key":null,"created_at":"2026-12-03T09:00:00.000Z","updated_at":null,"raw_text":null,"merchant":null,"merchant_id":null,"merchant_domain":null,"merchant_logo_url":null,"merchant_structured_name":null,"breakdown":null,"receipt_image_url":null,"localReceiptImagePath":null,"shared_member_ids":null,"split_group_id":null,"parent_recurring_id":null,"scheduled_occurrence_date":null,"recurring_confirmed_at":null,"recurring_confirmation_source":null,"bank_account_id":null,"account_id":null,"account_name":null,"account_icon":null,"account_color":null,"type":"expense","provider_pending":null,"provider_recurring":false,"analytics_class":null,"analytics_is_final":true,"analytics_spending_multiplier":null,"analytics_counts_toward_income":null,"is_recurring":false,"recurrence_rule":null,"client_record_id":null,"client_mutation_id":null,"idempotency_key":null}]}','2026-12-16T12:45:05.891723Z','2026-12-16T12:45:05.891723Z',0,'queued',NULL,NULL,0);
CREATE TABLE local_sync_cursors (
        entity_name TEXT NOT NULL,
        scope_key TEXT NOT NULL,
        cursor TEXT,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (entity_name, scope_key)
      );
INSERT INTO local_sync_cursors VALUES('mobile_delta_v5','a0000000-0000-4000-8000-00000000000a:all','{"changedAt":"2026-12-05T00:00:00.000Z","id":"d0000000-0000-4000-8000-000000000013"}','2026-12-16T12:45:05.880661Z');
INSERT INTO local_sync_cursors VALUES('mobile_transfer_delta_v1','a0000000-0000-4000-8000-00000000000a:all','{"changedAt":"2026-12-05T00:00:00.000Z"}','2026-12-16T12:45:05.881340Z');
CREATE TABLE monthly_summaries (
        scope_key TEXT NOT NULL,
        month TEXT NOT NULL,
        currency TEXT NOT NULL,
        income_cents INTEGER NOT NULL DEFAULT 0,
        expense_cents INTEGER NOT NULL DEFAULT 0,
        transaction_count INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (scope_key, month, currency)
      );
INSERT INTO monthly_summaries VALUES('a0000000-0000-4000-8000-00000000000a:personal','2026-12-01','EUR',0,6912,2,'2026-12-16T12:45:05.888952Z');
INSERT INTO monthly_summaries VALUES('a0000000-0000-4000-8000-00000000000a:personal','2026-12-01','USD',0,0,0,'2026-12-16T12:45:05.891935Z');
INSERT INTO monthly_summaries VALUES('household:c0000000-0000-4000-8000-00000000000c','2026-12-01','EUR',0,6600,2,'2026-12-16T12:45:05.879504Z');
INSERT INTO monthly_summaries VALUES('household:c0000000-0000-4000-8000-00000000000c','2026-12-01','USD',0,7000,1,'2026-12-16T12:45:05.890090Z');
INSERT INTO monthly_summaries VALUES('a0000000-0000-4000-8000-00000000000a:personal','2026-12-01','PHP',0,25000,1,'2026-12-16T12:45:05.886328Z');
INSERT INTO monthly_summaries VALUES('household:c0000000-0000-4000-8000-00000000000c','2026-12-01','KRW',0,1200000,1,'2026-12-16T12:45:05.887483Z');
CREATE TABLE category_monthly_summaries (
        scope_key TEXT NOT NULL,
        month TEXT NOT NULL,
        currency TEXT NOT NULL,
        category TEXT NOT NULL,
        type TEXT NOT NULL,
        amount_cents INTEGER NOT NULL DEFAULT 0,
        transaction_count INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (scope_key, month, currency, category, type)
      );
INSERT INTO category_monthly_summaries VALUES('household:c0000000-0000-4000-8000-00000000000c','2026-12-01','EUR','groceries','expense',4100,1,'2026-12-16T12:45:05.879504Z');
INSERT INTO category_monthly_summaries VALUES('household:c0000000-0000-4000-8000-00000000000c','2026-12-01','EUR','dining','expense',2500,1,'2026-12-16T12:45:05.879504Z');
INSERT INTO category_monthly_summaries VALUES('a0000000-0000-4000-8000-00000000000a:personal','2026-12-01','PHP','groceries','expense',25000,1,'2026-12-16T12:45:05.886328Z');
INSERT INTO category_monthly_summaries VALUES('household:c0000000-0000-4000-8000-00000000000c','2026-12-01','KRW','dining','expense',1200000,1,'2026-12-16T12:45:05.887483Z');
INSERT INTO category_monthly_summaries VALUES('a0000000-0000-4000-8000-00000000000a:personal','2026-12-01','EUR','dining','expense',5678,1,'2026-12-16T12:45:05.888952Z');
INSERT INTO category_monthly_summaries VALUES('a0000000-0000-4000-8000-00000000000a:personal','2026-12-01','EUR','groceries','expense',1234,1,'2026-12-16T12:45:05.888952Z');
INSERT INTO category_monthly_summaries VALUES('household:c0000000-0000-4000-8000-00000000000c','2026-12-01','USD','transport','expense',7000,1,'2026-12-16T12:45:05.890090Z');
CREATE TABLE wallet_balance_snapshots (
        scope_key TEXT NOT NULL,
        wallet_id TEXT NOT NULL,
        currency TEXT NOT NULL,
        balance_cents INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (scope_key, wallet_id, currency)
      );
CREATE TABLE local_transaction_tombstones (
        transaction_id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        household_id TEXT,
        scope_key TEXT NOT NULL,
        client_mutation_id TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'queued',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
INSERT INTO local_transaction_tombstones VALUES('d0000000-0000-4000-8000-000000000003','a0000000-0000-4000-8000-00000000000a',NULL,'a0000000-0000-4000-8000-00000000000a:personal','mobile:delete_transaction_d0000000-0000-4000-8000-000000000003_176500000000013_3','queued','2026-12-16T12:45:05.891386Z','2026-12-16T12:45:05.891386Z');
CREATE TABLE local_transaction_feed_cache (
        query_key TEXT PRIMARY KEY,
        is_complete INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL
      );
CREATE TABLE local_json_cache (
        namespace TEXT NOT NULL,
        cache_key TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        cached_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (namespace, cache_key)
      );
INSERT INTO local_json_cache VALUES('home_dashboard_snapshot','a0000000-0000-4000-8000-00000000000a:household:c0000000-0000-4000-8000-00000000000c:2026-12','{"spendingCents":13600}','2026-12-16T12:45:05.881986Z','2026-12-16T12:45:05.881986Z');
INSERT INTO local_json_cache VALUES('currency_rates','EUR','{"USD":1.08}','2026-12-16T12:45:05.882522Z','2026-12-16T12:45:05.882522Z');
CREATE TABLE local_category_remaps (
        user_id TEXT NOT NULL,
        transaction_type TEXT NOT NULL,
        from_category_name TEXT NOT NULL,
        to_category_name TEXT NOT NULL,
        use_count INTEGER NOT NULL DEFAULT 1,
        last_used_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (user_id, transaction_type, from_category_name)
      );
CREATE TABLE financial_reset_jobs (
      owner TEXT PRIMARY KEY, job TEXT NOT NULL);
DELETE FROM sqlite_sequence;
INSERT INTO sqlite_sequence VALUES('local_mutation_outbox',5);
CREATE INDEX idx_local_transactions_scope_date ON local_transactions(scope_key, date DESC, created_at DESC);
CREATE INDEX idx_local_transactions_search ON local_transactions(scope_key, merchant, raw_text, category);
CREATE INDEX idx_local_transactions_filter_currency ON local_transactions(scope_key, currency, date DESC, created_at DESC);
CREATE INDEX idx_local_transactions_filter_category ON local_transactions(scope_key, category, date DESC, created_at DESC);
CREATE INDEX idx_local_transactions_filter_wallet ON local_transactions(scope_key, wallet_id, date DESC, created_at DESC);
CREATE INDEX idx_local_outbox_retry ON local_mutation_outbox(status, retry_after, created_at);
CREATE INDEX idx_local_transaction_tombstones_scope ON local_transaction_tombstones(scope_key, updated_at DESC);
CREATE INDEX idx_local_transaction_tombstones_user ON local_transaction_tombstones(user_id, updated_at DESC);
CREATE INDEX idx_local_transaction_tombstones_household ON local_transaction_tombstones(household_id, updated_at DESC) WHERE household_id IS NOT NULL;
CREATE INDEX idx_local_json_cache_namespace_updated ON local_json_cache(namespace, updated_at DESC);
CREATE INDEX idx_local_category_remaps_user_type ON local_category_remaps(user_id, transaction_type, last_used_at DESC);
CREATE INDEX idx_local_transactions_scope_scheduled_occurrence ON local_transactions(scope_key, scheduled_occurrence_date DESC) WHERE scheduled_occurrence_date IS NOT NULL;
CREATE TRIGGER fence_reset_outbox
      BEFORE INSERT ON local_mutation_outbox WHEN EXISTS (
        SELECT 1 FROM financial_reset_jobs WHERE json_extract(job, '$.status') IS NOT 'failed')
      BEGIN SELECT RAISE(ABORT, 'Financial reset in progress'); END;
COMMIT;
PRAGMA user_version=14;
