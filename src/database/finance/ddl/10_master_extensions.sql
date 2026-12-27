-- Al Fattah ERP — Finance: additive extensions of shared objects. Plain source; tools/afgen/finance_install.py runs
-- each block as written (each block checks first and changes nothing when the extension is already present).
-- Nothing is dropped from the data model, renamed or narrowed. Existing rows keep their values; new columns of
-- existing rows are only filled where they are empty.

-- Access grants: the capability check becomes a superset with the Finance capabilities ACCOUNTANT, CASHIER,
-- AR_CLERK and FIN_CONTROLLER (AP_CLERK, APPROVER, VIEWER and ADMIN already exist). Every existing grant stays valid.
declare
  n number; l_cond varchar2(4000);
begin
  select count(*) into n from user_constraints where table_name = 'AFD_SEC_USER_ACCESS' and constraint_name = 'AFD_SECACC_CAP_CK';
  if n = 1 then
    select search_condition_vc into l_cond from user_constraints
     where table_name = 'AFD_SEC_USER_ACCESS' and constraint_name = 'AFD_SECACC_CAP_CK';
  end if;
  if n = 1 and instr(l_cond, 'FIN_CONTROLLER') > 0 then
    dbms_output.put_line('kept existing constraint AFD_SECACC_CAP_CK (Finance capabilities already allowed)');
  else
    if n = 1 then
      execute immediate 'alter table AFD_SEC_USER_ACCESS drop constraint AFD_SECACC_CAP_CK';
    end if;
    execute immediate q'~alter table AFD_SEC_USER_ACCESS add constraint AFD_SECACC_CAP_CK check (capability in ('ADMIN','VIEWER','REQUESTER','BUYER','APPROVER','RECEIVER','INSPECTOR','AP_CLERK','SUPPLIER_MANAGER','CONTRACT_MANAGER','SALES_REP','CUSTOMER_MANAGER','PRICING_MANAGER','CREDIT_CONTROLLER','DISPATCHER','BILLING_CLERK','ACCOUNTANT','CASHIER','AR_CLERK','FIN_CONTROLLER'))~';
    dbms_output.put_line('re-created constraint AFD_SECACC_CAP_CK as a superset with the Finance capabilities');
  end if;
end;
/
-- Chart of accounts: AFD_ACCOUNT_REFS (created by Purchase, used by item categories, requisitions, orders and
-- budgets) becomes the chart of accounts. New nullable / defaulted columns only; the class check becomes a superset.
declare
  n number;
  procedure add_col(p_col varchar2, p_def varchar2) is
  begin
    select count(*) into n from user_tab_columns where table_name = 'AFD_ACCOUNT_REFS' and column_name = p_col;
    if n = 0 then
      execute immediate 'alter table AFD_ACCOUNT_REFS add (' || p_col || ' ' || p_def || ')';
      dbms_output.put_line('added column AFD_ACCOUNT_REFS.' || p_col);
    end if;
  end;
begin
  add_col('PARENT_ID', 'number');
  add_col('ACCOUNT_TYPE', 'varchar2(20 char)');
  add_col('NORMAL_BALANCE', 'varchar2(1 char)');
  add_col('POSTING_FLAG', q'[varchar2(1 char) default on null 'Y' not null]');
  add_col('CONTROL_TYPE', q'[varchar2(12 char) default on null 'NONE' not null]');
  add_col('CASH_FLOW_CATEGORY', 'varchar2(12 char)');
  add_col('CONTRA_FLAG', q'[varchar2(1 char) default on null 'N' not null]');
  add_col('CURRENCY_CODE', 'char(3 char)');
  add_col('ALLOW_MANUAL', q'[varchar2(1 char) default on null 'Y' not null]');
  add_col('INTERCOMPANY_FLAG', q'[varchar2(1 char) default on null 'N' not null]');
  add_col('DESCRIPTION', 'varchar2(1000 char)');
  -- The account type and normal balance of existing purchase accounts follow from their class (only where still
  -- empty). One statement, so each existing account is updated once: its existing values stay as they are, the row
  -- trigger stamps the change (updated by/at, row version + 1) and the audit trigger records it.
  execute immediate q'[update AFD_ACCOUNT_REFS a set
      a.account_type = nvl(a.account_type, case a.account_class
        when 'INVENTORY' then 'ASSET' when 'ADVANCE' then 'ASSET' when 'TAX_INPUT' then 'ASSET' when 'ASSET' then 'ASSET'
        when 'GRNI' then 'LIABILITY' when 'AP' then 'LIABILITY' else 'EXPENSE' end),
      a.normal_balance = nvl(a.normal_balance, case when nvl(a.account_type, case a.account_class
        when 'INVENTORY' then 'ASSET' when 'ADVANCE' then 'ASSET' when 'TAX_INPUT' then 'ASSET' when 'ASSET' then 'ASSET'
        when 'GRNI' then 'LIABILITY' when 'AP' then 'LIABILITY' else 'EXPENSE' end) in ('ASSET','EXPENSE','COGS','OTHER_EXPENSE') then 'D' else 'C' end)
    where a.account_type is null or a.normal_balance is null]';
  dbms_output.put_line('existing accounts given an account type and normal balance from their class: ' || sql%rowcount);
  select count(*) into n from user_constraints where table_name = 'AFD_ACCOUNT_REFS' and constraint_name = 'AFD_ACREF_CLS_CK';
  if n = 1 then
    select count(*) into n from user_constraints where table_name = 'AFD_ACCOUNT_REFS' and constraint_name = 'AFD_ACREF_CLS_CK'
       and search_condition_vc like '%RECEIVABLE%';
    if n = 0 then
      execute immediate 'alter table AFD_ACCOUNT_REFS drop constraint AFD_ACREF_CLS_CK';
      execute immediate q'~alter table AFD_ACCOUNT_REFS add constraint AFD_ACREF_CLS_CK check (account_class in ('EXPENSE','INVENTORY','GRNI','AP','TAX_INPUT','ADVANCE','PRICE_VARIANCE','FREIGHT','CUSTOMS','ASSET','RECEIVABLE','REVENUE','COGS','BANK','CASH','EQUITY','LIABILITY','TAX_OUTPUT','OTHER_INCOME','OTHER_EXPENSE','ACCUM_DEP','PROVISION','GENERAL'))~';
      dbms_output.put_line('re-created constraint AFD_ACREF_CLS_CK as a superset with the Finance classes');
    end if;
  end if;
  for c in (select 'AFD_ACREF_TYPE_CK' cn, q'~check (account_type is null or account_type in ('ASSET','LIABILITY','EQUITY','REVENUE','COGS','EXPENSE','OTHER_INCOME','OTHER_EXPENSE'))~' cond from dual
            union all select 'AFD_ACREF_NB_CK', q'~check (normal_balance is null or normal_balance in ('D','C'))~' from dual
            union all select 'AFD_ACREF_FLAGS_CK', q'~check (posting_flag in ('Y','N') and contra_flag in ('Y','N') and allow_manual in ('Y','N') and intercompany_flag in ('Y','N'))~' from dual
            union all select 'AFD_ACREF_CTL_CK', q'~check (control_type in ('NONE','AR','AP','BANK','CASH','INVENTORY','GRNI','TAX','ADVANCE','RETAINED'))~' from dual
            union all select 'AFD_ACREF_CF_CK', q'~check (cash_flow_category is null or cash_flow_category in ('OPERATING','INVESTING','FINANCING','CASH'))~' from dual) loop
    select count(*) into n from user_constraints where table_name = 'AFD_ACCOUNT_REFS' and constraint_name = c.cn;
    if n = 0 then
      execute immediate 'alter table AFD_ACCOUNT_REFS add constraint ' || c.cn || ' ' || c.cond;
      dbms_output.put_line('added constraint ' || c.cn);
    end if;
  end loop;
  select count(*) into n from user_constraints where table_name = 'AFD_ACCOUNT_REFS' and constraint_name = 'AFD_ACREF_PARENT_FK';
  if n = 0 then
    execute immediate 'alter table AFD_ACCOUNT_REFS add constraint AFD_ACREF_PARENT_FK foreign key (parent_id, company_id) references AFD_ACCOUNT_REFS (account_ref_id, company_id)';
    dbms_output.put_line('added constraint AFD_ACREF_PARENT_FK');
  end if;
  select count(*) into n from user_indexes where index_name = 'AFD_ACREF_PARENT_IX';
  if n = 0 then
    execute immediate 'create index AFD_ACREF_PARENT_IX on AFD_ACCOUNT_REFS (parent_id)';
  end if;
end;
/
