-- raw_history only. Split from 00-CREATE.sql for the two-host database layout.
-- .32 holds this DB because all 33 rules read pacs008/pacs002 and .32 has the
-- best commit latency in the rig (4796 fdatasync ops/s) plus 32 GB for page cache.
create database raw_history;

\connect raw_history;

create table pacs002 (
    document jsonb not null,
    -- cast when querying
    creDtTm text generated always as (
        document -> 'FIToFIPmtSts' -> 'GrpHdr' ->> 'CreDtTm'
    ) stored,
    messageId text generated always as (
        document -> 'FIToFIPmtSts' -> 'GrpHdr' ->> 'MsgId'
    ) stored,
    endToEndId text generated always as (
        document -> 'FIToFIPmtSts' -> 'TxInfAndSts' ->> 'OrgnlEndToEndId'
    ) stored,
    tenantId text generated always as (
        document ->> 'TenantId' ) stored,
    constraint unique_msgid_pacs002 unique (messageId, tenantId),
    constraint message_id_not_null check (messageId is not null),
    constraint cre_dt_tm check (creDtTm is not null),
    primary key (endToEndId, tenantId)
);


create table pacs008 (
    document jsonb not null,
    -- cast when querying
    creDtTm text generated always as (
        document -> 'FIToFICstmrCdtTrf' -> 'GrpHdr' ->> 'CreDtTm'
    ) stored,
    messageId text generated always as (
        document -> 'FIToFICstmrCdtTrf' -> 'GrpHdr' ->> 'MsgId'
    ) stored,
    endToEndId text generated always as (
        document -> 'FIToFICstmrCdtTrf' -> 'CdtTrfTxInf' -> 'PmtId' ->> 'EndToEndId'
    ) stored,
    debtorAccountId text generated always as (
        document -> 'FIToFICstmrCdtTrf' -> 'CdtTrfTxInf' -> 'DbtrAcct' -> 'Id' -> 'Othr' -> 0 ->> 'Id'
    ) stored,
    creditorAccountId text generated always as (
        document -> 'FIToFICstmrCdtTrf' -> 'CdtTrfTxInf' -> 'CdtrAcct' -> 'Id' -> 'Othr' -> 0 ->> 'Id'
    ) stored,
    tenantId text generated always as (
        document ->> 'TenantId' ) stored,
    constraint unique_msgid_e2eid_pacs008 unique (messageId, tenantId),
    constraint message_id_not_null check (messageId is not null),
    constraint cre_dt_tm check (creDtTm is not null),
    constraint dbtr_acct_id_not_null check (debtorAccountId is not null),
    constraint cdtr_acct_id_not_null check (creditorAccountId is not null),
    primary key (endToEndId, tenantId)
);


create index idx_pacs008_dbtr_acct_id on pacs008 (debtorAccountId, tenantId);

create index idx_pacs008_cdtr_acct_id on pacs008 (creditorAccountId, tenantId);

create index idx_pacs008_credttm on pacs008 (creDtTm, tenantId);

create table pain001 (
    document jsonb not null,
    -- cast when querying
    creDtTm text generated always as (
        document -> 'CstmrCdtTrfInitn' -> 'GrpHdr' ->> 'CreDtTm'
    ) stored,
    messageId text generated always as (
        document -> 'CstmrCdtTrfInitn' -> 'GrpHdr' ->> 'MsgId'
    ) stored,
    endToEndId text generated always as (
        document -> 'CstmrCdtTrfInitn' -> 'PmtInf' -> 'CdtTrfTxInf' -> 'PmtId' ->> 'EndToEndId'
    ) stored,
    debtorAccountId text generated always as (
        document -> 'CstmrCdtTrfInitn' -> 'PmtInf' -> 'DbtrAcct' -> 'Id' -> 'Othr' -> 0 ->> 'Id'
    ) stored,
    creditorAccountId text generated always as (
        document -> 'CstmrCdtTrfInitn' -> 'PmtInf' -> 'CdtTrfTxInf' -> 'CdtrAcct' -> 'Id' -> 'Othr' -> 0 ->> 'Id'
    ) stored,
    tenantId text generated always as (
        document ->> 'TenantId' ) stored,
    constraint unique_msgid_e2eid_pain001 unique (messageId, tenantId),
    constraint message_id_not_null check (messageId is not null),
    constraint cre_dt_tm check (creDtTm is not null),
    constraint dbtr_acct_id_not_null check (debtorAccountId is not null),
    constraint cdtr_acct_id_not_null check (creditorAccountId is not null),
    primary key (endToEndId, tenantId)
);


create index idx_pain001_dbtr_acct_id on pain001 (debtorAccountId, tenantId);

create index idx_pain001_cdtr_acct_id on pain001 (creditorAccountId, tenantId);

create index idx_pain001_credttm on pain001 (creDtTm, tenantId);

create table pain013 (
    document jsonb not null,
    -- cast when querying
    creDtTm text generated always as (
        document -> 'CdtrPmtActvtnReq' -> 'GrpHdr' ->> 'CreDtTm'
    ) stored,
    messageId text generated always as (
        document -> 'CdtrPmtActvtnReq' -> 'GrpHdr' ->> 'MsgId'
    ) stored,
    endToEndId text generated always as (
        document -> 'CdtrPmtActvtnReq' -> 'PmtInf' -> 'CdtTrfTxInf' -> 'PmtId' ->> 'EndToEndId'
    ) stored,
    debtorAccountId text generated always as (
        document -> 'CdtrPmtActvtnReq' -> 'PmtInf' -> 'DbtrAcct' -> 'Id' -> 'Othr' -> 0 ->> 'Id'
    ) stored,
    creditorAccountId text generated always as (
        document -> 'CdtrPmtActvtnReq' -> 'PmtInf' -> 'CdtTrfTxInf' -> 'CdtrAcct' -> 'Id' -> 'Othr' -> 0 ->> 'Id'
    ) stored,
    tenantId text generated always as (
        document ->> 'TenantId' ) stored,
    constraint unique_msgid_e2eid_pain013 unique (messageId, tenantId),
    constraint message_id_not_null check (messageId is not null),
    constraint cre_dt_tm check (creDtTm is not null),
    constraint dbtr_acct_id_not_null check (debtorAccountId is not null),
    constraint cdtr_acct_id_not_null check (creditorAccountId is not null),
    primary key (endToEndId, tenantId)
);


create index idx_pain013_dbtr_acct_id on pain013 (debtorAccountId, tenantId);

create index idx_pain013_cdtr_acct_id on pain013 (creditorAccountId, tenantId);

create index idx_pain013_credttm on pain013 (creDtTm, tenantId);