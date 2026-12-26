-- Al Fattah ERP — Finance guard triggers. The ledger, subledgers and the event log change only through the Finance
-- packages (AFD_FIN.engine_active), never by a direct table write from a form or SQL session; posted journals and
-- their lines are immutable (corrections are reversal journals). Settings, posting profiles, tax rules and other setup
-- tables are writable from forms with the capability checked by their audit triggers.
create or replace trigger AFD_FIN_ENGINE_G1
before insert or update or delete on AFD_FIN_JOURNALS for each row
begin
  if not AFD_FIN.engine_active then
    raise_application_error(-20100, 'Journals are changed only through the Finance journal functions.');
  end if;
  if deleting then
    raise_application_error(-20100, 'Journals are never deleted; cancel or reverse them.');
  end if;
  if updating and :old.doc_status in ('POSTED','REVERSED') then
    -- a posted journal may only be marked reversed (with the reversing journal) or receive its number
    if :new.doc_status not in ('POSTED','REVERSED') or AFD_CORE.differs(:new.journal_date, :old.journal_date)
       or AFD_CORE.differs(:new.company_id, :old.company_id) or AFD_CORE.differs(:new.total_debit_base, :old.total_debit_base)
       or AFD_CORE.differs(:new.total_credit_base, :old.total_credit_base) or AFD_CORE.differs(:new.journal_no, :old.journal_no)
       or AFD_CORE.differs(:new.period_id, :old.period_id) then
      raise_application_error(-20100, 'A posted journal cannot be changed. Post a reversal instead.');
    end if;
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G2
before insert or update or delete on AFD_FIN_JOURNAL_LINES for each row
declare
  l_status varchar2(20);
  l_jid number;
begin
  if not AFD_FIN.engine_active then
    raise_application_error(-20100, 'Journal lines are changed only through the Finance journal functions.');
  end if;
  l_jid := case when deleting then :old.journal_id else :new.journal_id end;
  select max(doc_status) into l_status from AFD_FIN_JOURNALS where journal_id = l_jid;
  if l_status in ('POSTED','REVERSED') then
    raise_application_error(-20100, 'Lines of a posted journal cannot be changed.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G3
before insert or update or delete on AFD_FIN_EVENT_LOG
begin
  if deleting or not AFD_FIN.engine_active then
    raise_application_error(-20100, 'The Finance event log is written only by the accounting engine.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G4
before insert or update or delete on AFD_FIN_OPEN_ITEMS
begin
  if deleting or not AFD_FIN.engine_active then
    raise_application_error(-20100, 'Open items are maintained only by Finance postings and allocations.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G5
before insert or update or delete on AFD_FIN_ALLOCATIONS
begin
  if deleting or not AFD_FIN.engine_active then
    raise_application_error(-20100, 'Allocations are recorded only by the Finance allocation functions.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G6
before insert or update or delete on AFD_FIN_GRNI_LEDGER
begin
  if updating or deleting then
    raise_application_error(-20100, 'GRNI entries are permanent; corrections are new entries.');
  end if;
  if not AFD_FIN.engine_active then
    raise_application_error(-20100, 'GRNI entries are written only by the accounting engine.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G7
before insert or update or delete on AFD_FIN_VOUCHERS for each row
begin
  if not AFD_FIN.engine_active then
    raise_application_error(-20100, 'Vouchers are changed only through the Finance voucher functions.');
  end if;
  if deleting then
    raise_application_error(-20100, 'Vouchers are never deleted; cancel or reverse them.');
  end if;
  if updating and :old.doc_status in ('POSTED','REVERSED')
     and (AFD_CORE.differs(:new.amount, :old.amount) or AFD_CORE.differs(:new.voucher_date, :old.voucher_date)
          or AFD_CORE.differs(:new.party_id, :old.party_id) or AFD_CORE.differs(:new.bank_account_id, :old.bank_account_id)
          or :new.doc_status not in ('POSTED','REVERSED')) then
    raise_application_error(-20100, 'A posted voucher cannot be changed. Reverse it instead.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G8
before insert or update or delete on AFD_FIN_BANK_STATEMENTS
begin
  if deleting or not AFD_FIN.engine_active then
    raise_application_error(-20100, 'Bank statements are imported and reconciled only through the Finance bank functions.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G9
before insert or update or delete on AFD_FIN_BANK_STMT_LINES
begin
  if deleting or not AFD_FIN.engine_active then
    raise_application_error(-20100, 'Bank statement lines are matched only through the Finance bank functions.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G10
before insert or update or delete on AFD_FIN_DEPRECIATION
begin
  if updating or deleting or not AFD_FIN.engine_active then
    raise_application_error(-20100, 'Depreciation entries are written only by the depreciation run and are permanent.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G11
before insert or update or delete on AFD_FIN_ASSETS
begin
  if deleting or not AFD_FIN.engine_active then
    raise_application_error(-20100, 'Assets are changed only through the Finance asset functions.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G12
before insert or update or delete on AFD_FIN_PERIOD_ACTIONS
begin
  if updating or deleting or not AFD_FIN.engine_active then
    raise_application_error(-20100, 'Period actions are a permanent record written by the closing functions.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G13
before insert or update or delete on AFD_FIN_CLOSE_CHECKS
begin
  if deleting or not AFD_FIN.engine_active then
    raise_application_error(-20100, 'The closing checklist is written only by the closing functions.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G14
before insert or update or delete on AFD_FIN_REVALUATIONS
begin
  if updating or deleting or not AFD_FIN.engine_active then
    raise_application_error(-20100, 'Revaluations are written only by the revaluation function.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G15
before insert or update or delete on AFD_FIN_IC_LINKS
begin
  if updating or deleting or not AFD_FIN.engine_active then
    raise_application_error(-20100, 'Intercompany links are written only by the intercompany posting function.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G16
before insert or update or delete on AFD_FIN_BUDGET_REVISIONS
begin
  if updating or deleting or not AFD_FIN.engine_active then
    raise_application_error(-20100, 'Budget revisions are a permanent record written by the budget functions.');
  end if;
end;
/
create or replace trigger AFD_FIN_ENGINE_G17
before insert or update or delete on AFD_FIN_ROLE_CATALOG
begin
  if not AFD_CORE.is_installer then
    raise_application_error(-20100, 'The account role catalogue is reference data maintained by the installer.');
  end if;
end;
/
