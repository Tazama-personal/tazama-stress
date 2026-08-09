-- SPDX-License-Identifier: Apache-2.0
--
-- Measurement instrumentation and tuning indexes that the upstream 00-CREATE.sql
-- does NOT create, recovered from the schema dumps taken off the certified rig
-- before it was wiped.
--
-- These are not optional extras. Two of them ARE the metric:
--
--   raw_history.pacs002.ingest_at   when TMS wrote the arriving message
--   evaluation.written_at           when TADProc wrote the verdict
--
-- The round-trip latency this whole programme gates on is written_at - ingest_at,
-- differenced across two hosts. Without these columns there is no measurement at
-- all -- and the harness reads e.written_at directly, so a fresh deployment from
-- upstream schema fails at evidence collection rather than at deploy time, which is
-- a much later and more confusing place to find out.
--
-- clock_timestamp() rather than now(): now() is the transaction start time and is
-- constant within a transaction, so it would collapse the very interval being
-- measured.
--
-- The two JSONB expression indexes were added in earlier iterations (item-set-001
-- item-04 and item-14) and the certified 26 txn/s depends on them. Rules query
-- pacs008 by DataCache debtor account and by EndToEndId inside the document; without
-- an expression index those are sequential scans, so omitting them here would make
-- any new number non-comparable with the certified baseline.

-- ---------------------------------------------------------------- raw_history (.32)
\connect raw_history

alter table pacs002 add column if not exists ingest_at timestamp with time zone default clock_timestamp();
alter table pacs008 add column if not exists ingest_at timestamp with time zone default clock_timestamp();

-- rule queries reaching into the document rather than the generated columns
create index if not exists idx_pacs008_dc_dbtracctid
  on public.pacs008 using btree ((((document -> 'DataCache'::text) ->> 'dbtrAcctId'::text)), tenantid);

create index if not exists idx_pacs008_jsonb_e2eid
  on public.pacs008 using btree ((((((document -> 'FIToFICstmrCdtTrf'::text) -> 'CdtTrfTxInf'::text) -> 'PmtId'::text) ->> 'EndToEndId'::text)), tenantid);

-- the harness joins a temp id table against pacs002 on messageid every run
create index if not exists idx_pacs002_ingest_at on public.pacs002 using btree (ingest_at);
