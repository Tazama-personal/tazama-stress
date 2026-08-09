-- SPDX-License-Identifier: Apache-2.0
--
-- Verdict-side measurement instrumentation for .38, recovered from the certified
-- rig's schema dump. See 02-instrumentation.sql for why these are the metric rather
-- than an optional extra: round trip = evaluation.written_at - pacs002.ingest_at.
--
-- clock_timestamp(), not now(): now() is fixed for the whole transaction and would
-- collapse the interval being measured.
\connect evaluation

alter table evaluation add column if not exists written_at timestamp with time zone default clock_timestamp();
create index if not exists idx_eval_written_at on public.evaluation using btree (written_at);
