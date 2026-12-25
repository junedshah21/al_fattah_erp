-- Al Fattah ERP — Sales: additive extensions of shared objects. Plain source; tools/afgen/sales_install.py runs
-- each block as written (each block checks first and changes nothing when the extension is already present).
-- Nothing is dropped from the data model, renamed or narrowed. Existing rows keep their values.

-- Access grants (AFD_SEC_USER_ACCESS, created by Purchase): the capability check becomes a superset that adds the
-- Sales capabilities. Every existing value stays allowed, so every existing grant stays valid; the constraint is
-- validated against the existing rows when it is re-created.
declare
  n number; l_cond varchar2(4000);
begin
  select count(*) into n from user_constraints where table_name = 'AFD_SEC_USER_ACCESS' and constraint_name = 'AFD_SECACC_CAP_CK';
  if n = 1 then
    select search_condition_vc into l_cond from user_constraints
     where table_name = 'AFD_SEC_USER_ACCESS' and constraint_name = 'AFD_SECACC_CAP_CK';
  end if;
  if n = 1 and instr(l_cond, 'SALES_REP') > 0 then
    dbms_output.put_line('kept existing constraint AFD_SECACC_CAP_CK (Sales capabilities already allowed)');
  else
    if n = 1 then
      execute immediate 'alter table AFD_SEC_USER_ACCESS drop constraint AFD_SECACC_CAP_CK';
    end if;
    execute immediate q'~alter table AFD_SEC_USER_ACCESS add constraint AFD_SECACC_CAP_CK check (capability in ('ADMIN','VIEWER','REQUESTER','BUYER','APPROVER','RECEIVER','INSPECTOR','AP_CLERK','SUPPLIER_MANAGER','CONTRACT_MANAGER','SALES_REP','CUSTOMER_MANAGER','PRICING_MANAGER','CREDIT_CONTROLLER','DISPATCHER','BILLING_CLERK'))~';
    dbms_output.put_line('re-created constraint AFD_SECACC_CAP_CK as a superset with the Sales capabilities');
  end if;
end;
/
