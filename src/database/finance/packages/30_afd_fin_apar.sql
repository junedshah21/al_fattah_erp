-- Al Fattah ERP — Finance: receivables and payables subledger (open items and allocations) and cash / bank vouchers.
-- Open items are created only by posted journals (invoices, notes, vouchers); an allocation settles a positive item of
-- a party with a negative item of the same party and currency and posts the realised exchange difference. Vouchers
-- record payments and receipts that happened outside the system: no bank is contacted and no money is moved.
create or replace package AFD_FIN_APAR authid definer as
  ---------------------------------------------------------------- engine interface
  function  new_open_item(p_company_id in number, p_party_type in varchar2, p_party_id in number, p_kind in varchar2,
                          p_doc_type in varchar2, p_doc_id in number, p_doc_no in varchar2, p_doc_date in date, p_due_date in date,
                          p_currency in varchar2, p_rate in number, p_amount in number, p_amount_base in number,
                          p_account_ref_id in number, p_journal_id in number)
                          return number accessible by (package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_CLOSE);
  -- Settles p_amount (default: as much as possible) between a positive and a negative item. Returns the allocation id
  -- (null when nothing could be settled).
  function  allocate_internal(p_pos_item_id in number, p_neg_item_id in number, p_amount in number default null, p_date in date default null)
                          return number accessible by (package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_CLOSE);
  -- Settles an item against the oldest open opposite items of the same party and currency. Returns the amount settled.
  function  auto_allocate(p_open_item_id in number) return number accessible by (package AFD_FIN_APAR, package AFD_FIN_ENG);
  -- Cancels a fully open item (reversal of its document). Refuses when anything is allocated.
  procedure cancel_open_item(p_open_item_id in number) accessible by (package AFD_FIN_APAR, package AFD_FIN_ENG);
  -- Draft voucher for the cashier (payment requests from Purchase, advance references from Sales).
  function  draft_voucher(p_company_id in number, p_type in varchar2, p_purpose in varchar2, p_date in date,
                          p_party_type in varchar2, p_party_id in number, p_currency in varchar2, p_amount in number,
                          p_narration in varchar2, p_source_module in varchar2, p_source_doc_type in varchar2, p_source_doc_id in number,
                          p_event_id in number, p_target_open_item_id in number default null)
                          return number accessible by (package AFD_FIN_ENG);
  procedure voucher_decided(p_voucher_id in number, p_result in varchar2, p_comments in varchar2) accessible by (package AFD_FIN_GL);
  function  party_label(p_party_type in varchar2, p_party_id in number) return varchar2;

  ---------------------------------------------------------------- user API
  function  allocate(p_pos_item_id in number, p_neg_item_id in number, p_amount in number, p_date in date,
                     p_request_key in varchar2 default null) return number;
  procedure unallocate(p_allocation_id in number, p_date in date, p_reason in varchar2);
  -- Writes off the open balance of a customer invoice as a bad debt (financial controller).
  function  write_off(p_open_item_id in number, p_date in date, p_reason in varchar2, p_request_key in varchar2 default null) return number;

  function  bank_account_create(p_company_id in number, p_code in varchar2, p_name in varchar2, p_kind in varchar2,
                                p_currency in varchar2, p_account_ref_id in number, p_bank_id in number default null,
                                p_last4 in varchar2 default null, p_ifsc in varchar2 default null, p_branch_id in number default null) return number;
  -- Types PAYMENT, RECEIPT, CONTRA, PETTY_CASH; purposes SETTLEMENT, ADVANCE, ON_ACCOUNT, EXPENSE, INCOME, TRANSFER, REFUND.
  function  voucher_create(p_company_id in number, p_type in varchar2, p_purpose in varchar2, p_date in date,
                           p_bank_account_id in number, p_party_type in varchar2, p_party_id in number, p_currency in varchar2,
                           p_rate in number, p_amount in number, p_wht_section_id in number default null,
                           p_expense_account_id in number default null, p_cost_center_id in number default null,
                           p_reference in varchar2 default null, p_narration in varchar2 default null,
                           p_to_bank_account_id in number default null, p_target_open_item_id in number default null,
                           p_request_key in varchar2 default null) return number;
  procedure voucher_set_bank(p_voucher_id in number, p_bank_account_id in number, p_date in date default null, p_rate in number default null);
  -- Posts directly or starts the approval required by the company policy. Returns POSTED or SUBMITTED.
  function  voucher_submit(p_voucher_id in number, p_request_key in varchar2 default null) return varchar2;
  procedure voucher_cancel(p_voucher_id in number, p_reason in varchar2);
  -- Reverses a posted voucher: its allocations are undone, its open item cancelled and its journal reversed.
  procedure voucher_reverse(p_voucher_id in number, p_date in date, p_reason in varchar2);
  function  wht_amount(p_wht_section_id in number, p_amount in number, p_date in date) return number;
end AFD_FIN_APAR;
/
create or replace package body AFD_FIN_APAR as
  function vdoc(p_type in varchar2) return varchar2 is
  begin
    return case p_type when 'PAYMENT' then 'FIN_PAYMENT' when 'RECEIPT' then 'FIN_RECEIPT' when 'CONTRA' then 'FIN_CONTRA' else 'PETTY_CASH' end;
  end;

  function party_label(p_party_type in varchar2, p_party_id in number) return varchar2 is
    l varchar2(400);
  begin
    if p_party_type = 'SUPPLIER' then
      select supplier_code || ' ' || legal_name into l from AFD_PUR_SUPPLIERS where supplier_id = p_party_id;
    elsif p_party_type = 'CUSTOMER' then
      select customer_code || ' ' || legal_name into l from AFD_SAL_CUSTOMERS where customer_id = p_party_id;
    end if;
    return l;
  exception when no_data_found then return p_party_type || ' #' || p_party_id;
  end;

  procedure assert_party(p_company_id in number, p_party_type in varchar2, p_party_id in number) is
    n pls_integer;
  begin
    if p_party_type = 'SUPPLIER' then
      select count(*) into n from AFD_PUR_SUPPLIERS where supplier_id = p_party_id and company_id = p_company_id;
    elsif p_party_type = 'CUSTOMER' then
      select count(*) into n from AFD_SAL_CUSTOMERS where customer_id = p_party_id and company_id = p_company_id;
    else
      n := 0;
    end if;
    if n = 0 then AFD_CORE.fail('The ' || lower(nvl(p_party_type, 'party')) || ' does not belong to this company.', -20100); end if;
  end;

  procedure assert_party_cap(p_company_id in number, p_party_type in varchar2) is
  begin
    AFD_FIN.assert_any(p_company_id, case p_party_type when 'SUPPLIER' then 'AP_CLERK,ACCOUNTANT,FIN_CONTROLLER'
                                                       else 'AR_CLERK,ACCOUNTANT,FIN_CONTROLLER' end);
  end;

  ---------------------------------------------------------------- open items
  function new_open_item(p_company_id in number, p_party_type in varchar2, p_party_id in number, p_kind in varchar2,
                         p_doc_type in varchar2, p_doc_id in number, p_doc_no in varchar2, p_doc_date in date, p_due_date in date,
                         p_currency in varchar2, p_rate in number, p_amount in number, p_amount_base in number,
                         p_account_ref_id in number, p_journal_id in number)
                         return number accessible by (package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_CLOSE) is
    l_id number;
  begin
    if nvl(p_amount, 0) = 0 then return null; end if;
    if sign(p_amount) <> sign(p_amount_base) and p_amount_base <> 0 then AFD_CORE.fail('Internal check: open item signs differ.'); end if;
    AFD_FIN.enter;
    begin
      insert into AFD_FIN_OPEN_ITEMS (company_id, party_type, party_id, item_kind, doc_type, doc_id, doc_no, doc_date, due_date,
                                      currency_code, exchange_rate, amount, amount_base, open_amount, open_amount_base, account_ref_id, journal_id)
      values (p_company_id, p_party_type, p_party_id, p_kind, p_doc_type, p_doc_id, p_doc_no, p_doc_date, nvl(p_due_date, p_doc_date),
              p_currency, nvl(p_rate, 1), p_amount, p_amount_base, p_amount, p_amount_base, p_account_ref_id, p_journal_id)
      returning open_item_id into l_id;
    exception
      when dup_val_on_index then AFD_FIN.leave; AFD_CORE.fail('An open item for ' || p_doc_no || ' already exists.', -20101);
      when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    return l_id;
  end;

  procedure set_item(p_id in number, p_open in number, p_open_base in number) is
  begin
    AFD_FIN.enter;
    begin
      update AFD_FIN_OPEN_ITEMS
         set open_amount = p_open, open_amount_base = case when p_open = 0 then 0 else p_open_base end,
             item_status = case when p_open = 0 then 'SETTLED' when p_open = amount then 'OPEN' else 'PARTIAL' end
       where open_item_id = p_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
  end;

  function allocate_internal(p_pos_item_id in number, p_neg_item_id in number, p_amount in number default null, p_date in date default null)
                         return number accessible by (package AFD_FIN_APAR, package AFD_FIN_ENG, package AFD_FIN_CLOSE) is
    p AFD_FIN_OPEN_ITEMS%rowtype; q AFD_FIN_OPEN_ITEMS%rowtype; l_amt number; l_pb number; l_nb number; l_diff number;
    l_date date; l_j number; l_line number; l_no varchar2(30); l_id number;
  begin
    -- lock in id order (two allocations touching the same items never deadlock)
    for r in (select open_item_id from AFD_FIN_OPEN_ITEMS where open_item_id in (p_pos_item_id, p_neg_item_id) order by open_item_id for update) loop
      null;
    end loop;
    select * into p from AFD_FIN_OPEN_ITEMS where open_item_id = p_pos_item_id;
    select * into q from AFD_FIN_OPEN_ITEMS where open_item_id = p_neg_item_id;
    if p.company_id <> q.company_id or p.party_type <> q.party_type or p.party_id <> q.party_id then
      AFD_CORE.fail('Both items must belong to the same party.');
    end if;
    if p.currency_code <> q.currency_code then AFD_CORE.fail('Both items must be in the same currency.'); end if;
    if p.open_amount <= 0 or q.open_amount >= 0 or p.item_status = 'CANCELLED' or q.item_status = 'CANCELLED' then
      AFD_CORE.fail('Choose an open item that the party owes and an open item that settles it.');
    end if;
    l_amt := least(p.open_amount, -q.open_amount, nvl(p_amount, p.open_amount));
    if l_amt <= 0 then return null; end if;
    if p_amount is not null and p_amount > least(p.open_amount, -q.open_amount) then
      AFD_CORE.fail('Only ' || least(p.open_amount, -q.open_amount) || ' ' || p.currency_code || ' can be settled between these items.');
    end if;
    -- base value of the settled part of each item (the last part takes the exact remainder)
    l_pb := case when l_amt = p.open_amount then p.open_amount_base else AFD_FIN.round_base(p.company_id, l_amt / p.amount * p.amount_base) end;
    l_nb := case when l_amt = -q.open_amount then -q.open_amount_base else AFD_FIN.round_base(p.company_id, l_amt / -q.amount * -q.amount_base) end;
    l_date := nvl(p_date, greatest(p.doc_date, q.doc_date));
    if p.account_ref_id <> q.account_ref_id or l_pb <> l_nb then
      l_j := AFD_FIN_GL.new_journal(p.company_id, 'AUTO', l_date, p.currency_code, case when l_amt <> 0 then round(l_pb / l_amt, 10) else 1 end,
                                    substr('Settlement ' || p.doc_no || ' / ' || q.doc_no, 1, 400), 'FINANCE', 'ALLOCATION');
      if p.party_type = 'CUSTOMER' then
        l_line := AFD_FIN_GL.line_signed(l_j, p.account_ref_id, -l_pb, 'Settled ' || p.doc_no, null, p.party_type, p.party_id,
                                         p_open_item_id => p.open_item_id, p_amount_txn => l_amt);
        l_line := AFD_FIN_GL.line_signed(l_j, q.account_ref_id, l_nb, 'Settled by ' || q.doc_no, null, q.party_type, q.party_id,
                                         p_open_item_id => q.open_item_id, p_amount_txn => l_amt);
        l_diff := l_pb - l_nb;
      else
        l_line := AFD_FIN_GL.line_signed(l_j, p.account_ref_id, l_pb, 'Settled ' || p.doc_no, null, p.party_type, p.party_id,
                                         p_open_item_id => p.open_item_id, p_amount_txn => l_amt);
        l_line := AFD_FIN_GL.line_signed(l_j, q.account_ref_id, -l_nb, 'Settled by ' || q.doc_no, null, q.party_type, q.party_id,
                                         p_open_item_id => q.open_item_id, p_amount_txn => l_amt);
        l_diff := l_nb - l_pb;
      end if;
      if l_diff > 0 then
        l_line := AFD_FIN_GL.line_signed(l_j, AFD_FIN.account(p.company_id, 'FX_LOSS', l_date), l_diff, 'Realised exchange loss', 'FX_LOSS',
                                         p_amount_txn => 0);
      elsif l_diff < 0 then
        l_line := AFD_FIN_GL.line_signed(l_j, AFD_FIN.account(p.company_id, 'FX_GAIN', l_date), l_diff, 'Realised exchange gain', 'FX_GAIN',
                                         p_amount_txn => 0);
      end if;
      l_no := AFD_FIN_GL.post_system(l_j);
    end if;
    set_item(p.open_item_id, p.open_amount - l_amt, p.open_amount_base - l_pb);
    set_item(q.open_item_id, q.open_amount + l_amt, q.open_amount_base + l_nb);
    AFD_FIN.enter;
    begin
      insert into AFD_FIN_ALLOCATIONS (company_id, pos_item_id, neg_item_id, amount, pos_base, neg_base, fx_difference_base, allocation_date, journal_id)
      values (p.company_id, p.open_item_id, q.open_item_id, l_amt, l_pb, l_nb,
              case when p.party_type = 'CUSTOMER' then l_pb - l_nb else l_nb - l_pb end, l_date, l_j)
      returning allocation_id into l_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    return l_id;
  exception when no_data_found then AFD_CORE.fail('Open item not found.');
  end;

  function auto_allocate(p_open_item_id in number) return number accessible by (package AFD_FIN_APAR, package AFD_FIN_ENG) is
    i AFD_FIN_OPEN_ITEMS%rowtype; l_done number := 0; l_id number; l_open number;
  begin
    select * into i from AFD_FIN_OPEN_ITEMS where open_item_id = p_open_item_id;
    for o in (select open_item_id from AFD_FIN_OPEN_ITEMS
               where company_id = i.company_id and party_type = i.party_type and party_id = i.party_id
                 and currency_code = i.currency_code and item_status in ('OPEN','PARTIAL')
                 and sign(open_amount) = -sign(i.amount) and open_item_id <> i.open_item_id
               order by due_date, doc_date, open_item_id) loop
      select open_amount into l_open from AFD_FIN_OPEN_ITEMS where open_item_id = i.open_item_id;
      exit when l_open = 0;
      if i.amount > 0 then
        l_id := allocate_internal(i.open_item_id, o.open_item_id);
      else
        l_id := allocate_internal(o.open_item_id, i.open_item_id);
      end if;
      if l_id is not null then
        select l_done + amount into l_done from AFD_FIN_ALLOCATIONS where allocation_id = l_id;
      end if;
    end loop;
    return l_done;
  end;

  procedure cancel_open_item(p_open_item_id in number) accessible by (package AFD_FIN_APAR, package AFD_FIN_ENG) is
    i AFD_FIN_OPEN_ITEMS%rowtype;
  begin
    select * into i from AFD_FIN_OPEN_ITEMS where open_item_id = p_open_item_id for update;
    if i.item_status = 'CANCELLED' then return; end if;
    if i.open_amount <> i.amount then
      AFD_CORE.fail('Item ' || i.doc_no || ' is partly or fully settled. Undo its allocations first.');
    end if;
    AFD_FIN.enter;
    begin
      update AFD_FIN_OPEN_ITEMS set item_status = 'CANCELLED', open_amount = 0, open_amount_base = 0 where open_item_id = i.open_item_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
  exception when no_data_found then AFD_CORE.fail('Open item not found.');
  end;

  function allocate(p_pos_item_id in number, p_neg_item_id in number, p_amount in number, p_date in date,
                    p_request_key in varchar2 default null) return number is
    i AFD_FIN_OPEN_ITEMS%rowtype; l_id number;
  begin
    select * into i from AFD_FIN_OPEN_ITEMS where open_item_id = p_pos_item_id;
    assert_party_cap(i.company_id, i.party_type);
    if nvl(p_amount, 0) <= 0 then AFD_CORE.fail('Enter a positive amount to settle.'); end if;
    AFD_CORE.claim_request(p_request_key, 'FIN_ALLOCATE');
    l_id := allocate_internal(p_pos_item_id, p_neg_item_id, p_amount, nvl(p_date, trunc(sysdate)));
    AFD_FIN.hist(i.company_id, 'FIN_ALLOCATION', l_id, i.doc_no, 'ALLOCATED', null, null, p_amount || ' ' || i.currency_code);
    return l_id;
  exception when no_data_found then AFD_CORE.fail('Open item not found.');
  end;

  procedure unallocate_internal(p_allocation_id in number, p_date in date, p_reason in varchar2) is
    a AFD_FIN_ALLOCATIONS%rowtype; p AFD_FIN_OPEN_ITEMS%rowtype; q AFD_FIN_OPEN_ITEMS%rowtype; l_j number;
  begin
    select * into a from AFD_FIN_ALLOCATIONS where allocation_id = p_allocation_id for update;
    if a.alloc_status <> 'ACTIVE' then AFD_CORE.fail('The allocation is already undone.'); end if;
    select * into p from AFD_FIN_OPEN_ITEMS where open_item_id = a.pos_item_id for update;
    select * into q from AFD_FIN_OPEN_ITEMS where open_item_id = a.neg_item_id for update;
    if a.journal_id is not null then
      l_j := AFD_FIN_GL.reverse_internal(a.journal_id, nvl(p_date, trunc(sysdate)), nvl(p_reason, 'Allocation undone'));
    end if;
    set_item(p.open_item_id, p.open_amount + a.amount, p.open_amount_base + a.pos_base);
    set_item(q.open_item_id, q.open_amount - a.amount, q.open_amount_base - a.neg_base);
    AFD_FIN.enter;
    begin
      update AFD_FIN_ALLOCATIONS set alloc_status = 'REVERSED' where allocation_id = a.allocation_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
  exception when no_data_found then AFD_CORE.fail('Allocation not found.');
  end;

  procedure unallocate(p_allocation_id in number, p_date in date, p_reason in varchar2) is
    a AFD_FIN_ALLOCATIONS%rowtype; p AFD_FIN_OPEN_ITEMS%rowtype;
  begin
    select * into a from AFD_FIN_ALLOCATIONS where allocation_id = p_allocation_id;
    select * into p from AFD_FIN_OPEN_ITEMS where open_item_id = a.pos_item_id;
    assert_party_cap(a.company_id, p.party_type);
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason.'); end if;
    unallocate_internal(p_allocation_id, p_date, p_reason);
    AFD_FIN.hist(a.company_id, 'FIN_ALLOCATION', a.allocation_id, p.doc_no, 'UNALLOCATED', 'ACTIVE', 'REVERSED', p_reason);
  exception when no_data_found then AFD_CORE.fail('Allocation not found.');
  end;

  function write_off(p_open_item_id in number, p_date in date, p_reason in varchar2, p_request_key in varchar2 default null) return number is
    i AFD_FIN_OPEN_ITEMS%rowtype; l_j number; l_line number; l_no varchar2(30); l_adj number; l_alloc number; l_base number;
  begin
    select * into i from AFD_FIN_OPEN_ITEMS where open_item_id = p_open_item_id for update;
    AFD_FIN.assert_cap(i.company_id, 'FIN_CONTROLLER');
    if i.party_type <> 'CUSTOMER' or i.open_amount <= 0 then AFD_CORE.fail('Only an open customer receivable can be written off.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the write-off.'); end if;
    AFD_CORE.claim_request(p_request_key, 'FIN_WRITE_OFF');
    l_base := i.open_amount_base;
    l_j := AFD_FIN_GL.new_journal(i.company_id, 'AUTO', nvl(p_date, trunc(sysdate)), i.currency_code, round(l_base / i.open_amount, 10),
                                  substr('Bad debt write-off ' || i.doc_no || ': ' || p_reason, 1, 400), 'FINANCE', 'WRITE_OFF', i.open_item_id, i.doc_no);
    l_line := AFD_FIN_GL.line_signed(l_j, AFD_FIN.account(i.company_id, 'BAD_DEBT_EXPENSE', p_date), l_base, 'Bad debt ' || i.doc_no,
                                     'BAD_DEBT_EXPENSE', p_amount_txn => i.open_amount);
    l_adj := new_open_item(i.company_id, i.party_type, i.party_id, 'ADJUSTMENT', 'WRITE_OFF', l_j, 'WO-' || i.doc_no, nvl(p_date, trunc(sysdate)),
                           null, i.currency_code, i.exchange_rate, -i.open_amount, -l_base, i.account_ref_id, l_j);
    l_line := AFD_FIN_GL.line_signed(l_j, i.account_ref_id, -l_base, 'Write-off ' || i.doc_no, 'AR_CONTROL', i.party_type, i.party_id,
                                     p_open_item_id => l_adj, p_amount_txn => i.open_amount);
    l_no := AFD_FIN_GL.post_system(l_j);
    l_alloc := allocate_internal(i.open_item_id, l_adj, i.open_amount, nvl(p_date, trunc(sysdate)));
    AFD_FIN.hist(i.company_id, 'FIN_OPEN_ITEM', i.open_item_id, i.doc_no, 'WRITTEN_OFF', i.item_status, 'SETTLED', p_reason);
    return l_j;
  exception when no_data_found then AFD_CORE.fail('Open item not found.');
  end;

  ---------------------------------------------------------------- bank accounts
  function bank_account_create(p_company_id in number, p_code in varchar2, p_name in varchar2, p_kind in varchar2,
                               p_currency in varchar2, p_account_ref_id in number, p_bank_id in number default null,
                               p_last4 in varchar2 default null, p_ifsc in varchar2 default null, p_branch_id in number default null) return number is
    l_id number; n pls_integer;
  begin
    AFD_FIN.assert_cap(p_company_id, 'FIN_CONTROLLER');
    select count(*) into n from AFD_ACCOUNT_REFS where account_ref_id = p_account_ref_id and company_id = p_company_id
       and control_type in ('BANK','CASH') and status = 'ACTIVE' and posting_flag = 'Y';
    if n = 0 then AFD_CORE.fail('Link the bank account to an active bank or cash ledger account of this company.'); end if;
    insert into AFD_FIN_BANK_ACCOUNTS (company_id, account_code, account_name, account_kind, bank_id, account_no_last4, ifsc_code,
                                       currency_code, account_ref_id, branch_id)
    values (p_company_id, upper(trim(p_code)), trim(p_name), p_kind, p_bank_id, p_last4, upper(p_ifsc), upper(nvl(p_currency, AFD_FIN.base_currency(p_company_id))), p_account_ref_id, p_branch_id)
    returning bank_account_id into l_id;
    return l_id;
  exception when dup_val_on_index then AFD_CORE.fail('This bank account code already exists.', -20101);
  end;

  ---------------------------------------------------------------- vouchers
  function vch(p_id in number, p_lock in boolean default false) return AFD_FIN_VOUCHERS%rowtype is
    v AFD_FIN_VOUCHERS%rowtype;
  begin
    if p_lock then select * into v from AFD_FIN_VOUCHERS where voucher_id = p_id for update;
    else select * into v from AFD_FIN_VOUCHERS where voucher_id = p_id; end if;
    return v;
  exception when no_data_found then AFD_CORE.fail('Voucher not found.');
  end;

  function wht_amount(p_wht_section_id in number, p_amount in number, p_date in date) return number is
    w AFD_FIN_WHT_SECTIONS%rowtype;
  begin
    if p_wht_section_id is null then return 0; end if;
    select * into w from AFD_FIN_WHT_SECTIONS where wht_section_id = p_wht_section_id;
    if w.status <> 'ACTIVE' or p_date < w.effective_from or (w.effective_to is not null and p_date > w.effective_to) then
      AFD_CORE.fail('Withholding section ' || w.section_code || ' is not effective on ' || to_char(p_date, 'YYYY-MM-DD') || '.');
    end if;
    if p_amount < w.threshold_amount then return 0; end if;
    return round(p_amount * w.rate_pct / 100, 2);
  exception when no_data_found then AFD_CORE.fail('Withholding section not found.');
  end;

  procedure check_voucher(v in AFD_FIN_VOUCHERS%rowtype) is
    b AFD_FIN_BANK_ACCOUNTS%rowtype; n pls_integer;
  begin
    if v.voucher_type = 'CONTRA' and v.purpose <> 'TRANSFER' or v.voucher_type <> 'CONTRA' and v.purpose = 'TRANSFER' then
      AFD_CORE.fail('Transfers between bank and cash accounts are contra vouchers.');
    end if;
    if v.voucher_type = 'PAYMENT' and v.purpose = 'INCOME' or v.voucher_type = 'RECEIPT' and v.purpose = 'EXPENSE' then
      AFD_CORE.fail('Choose a purpose that matches the voucher type.');
    end if;
    if v.voucher_type = 'PETTY_CASH' and v.purpose <> 'EXPENSE' then AFD_CORE.fail('A petty cash voucher records an expense.'); end if;
    if v.purpose in ('SETTLEMENT','ADVANCE','ON_ACCOUNT','REFUND') then
      if v.party_type is null then AFD_CORE.fail('Choose the supplier or customer.'); end if;
      assert_party(v.company_id, v.party_type, v.party_id);
      if v.purpose in ('SETTLEMENT','ADVANCE','ON_ACCOUNT') and
         (v.voucher_type = 'PAYMENT' and v.party_type <> 'SUPPLIER' or v.voucher_type = 'RECEIPT' and v.party_type <> 'CUSTOMER') then
        AFD_CORE.fail('Payments settle suppliers and receipts settle customers; use the refund purpose otherwise.');
      end if;
      if v.purpose = 'REFUND' and (v.voucher_type = 'PAYMENT' and v.party_type <> 'CUSTOMER' or v.voucher_type = 'RECEIPT' and v.party_type <> 'SUPPLIER') then
        AFD_CORE.fail('A refund is paid to a customer or received from a supplier.');
      end if;
    end if;
    if v.purpose in ('EXPENSE','INCOME') then
      if v.expense_account_id is null then AFD_CORE.fail('Choose the expense or income account.'); end if;
      select count(*) into n from AFD_ACCOUNT_REFS where account_ref_id = v.expense_account_id and company_id = v.company_id
         and status = 'ACTIVE' and posting_flag = 'Y' and allow_manual = 'Y';
      if n = 0 then AFD_CORE.fail('Choose an active posting account that allows direct entries.'); end if;
    end if;
    if v.bank_account_id is not null then
      select * into b from AFD_FIN_BANK_ACCOUNTS where bank_account_id = v.bank_account_id;
      if b.company_id <> v.company_id or b.status <> 'ACTIVE' then AFD_CORE.fail('Choose an active bank or cash account of this company.'); end if;
      if b.currency_code <> v.currency_code then
        AFD_CORE.fail('The voucher currency must be the currency of the bank account (' || b.currency_code || ').');
      end if;
      if v.voucher_type = 'PETTY_CASH' and b.account_kind <> 'PETTY_CASH' then AFD_CORE.fail('Choose a petty cash account.'); end if;
    end if;
    if v.to_bank_account_id is not null then
      select * into b from AFD_FIN_BANK_ACCOUNTS where bank_account_id = v.to_bank_account_id;
      if b.company_id <> v.company_id or b.status <> 'ACTIVE' or b.currency_code <> v.currency_code then
        AFD_CORE.fail('Transfers need two active accounts of this company in the same currency.');
      end if;
    end if;
    if v.wht_amount > 0 and not (v.voucher_type = 'PAYMENT' and v.purpose in ('SETTLEMENT','ADVANCE','ON_ACCOUNT','EXPENSE')
                                 or v.voucher_type = 'RECEIPT' and v.purpose in ('SETTLEMENT','ON_ACCOUNT')) then
      AFD_CORE.fail('Tax deducted at source applies to supplier payments, expenses and customer receipts only.');
    end if;
  exception when no_data_found then AFD_CORE.fail('Bank account not found.');
  end;

  function draft_voucher(p_company_id in number, p_type in varchar2, p_purpose in varchar2, p_date in date,
                         p_party_type in varchar2, p_party_id in number, p_currency in varchar2, p_amount in number,
                         p_narration in varchar2, p_source_module in varchar2, p_source_doc_type in varchar2, p_source_doc_id in number,
                         p_event_id in number, p_target_open_item_id in number default null)
                         return number accessible by (package AFD_FIN_ENG) is
    l_id number; l_bank number;
  begin
    -- the default bank account of the currency, if there is exactly one; otherwise the cashier chooses
    select case when count(*) = 1 then max(bank_account_id) end into l_bank from AFD_FIN_BANK_ACCOUNTS
     where company_id = p_company_id and status = 'ACTIVE' and account_kind = 'BANK' and currency_code = upper(p_currency);
    AFD_FIN.enter;
    begin
      insert into AFD_FIN_VOUCHERS (company_id, voucher_type, purpose, voucher_date, bank_account_id, party_type, party_id, currency_code,
                                    exchange_rate, amount, narration, source_module, source_doc_type, source_doc_id, source_event_id,
                                    target_open_item_id)
      values (p_company_id, p_type, p_purpose, p_date, l_bank, p_party_type, p_party_id, upper(p_currency),
              AFD_CORE.fx_rate(p_company_id, p_currency, AFD_FIN.base_currency(p_company_id), p_date), p_amount,
              substr(p_narration, 1, 400), p_source_module, p_source_doc_type, p_source_doc_id, p_event_id, p_target_open_item_id)
      returning voucher_id into l_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    AFD_CORE.notify(p_company_id, 'FINANCE', 'Voucher to complete', initcap(lower(p_type)) || ' voucher draft from ' || p_source_doc_type
                    || ' awaits the cashier. Nothing has been paid.', p_capability => 'CASHIER', p_doc_type => vdoc(p_type), p_doc_id => l_id);
    return l_id;
  end;

  function voucher_create(p_company_id in number, p_type in varchar2, p_purpose in varchar2, p_date in date,
                          p_bank_account_id in number, p_party_type in varchar2, p_party_id in number, p_currency in varchar2,
                          p_rate in number, p_amount in number, p_wht_section_id in number default null,
                          p_expense_account_id in number default null, p_cost_center_id in number default null,
                          p_reference in varchar2 default null, p_narration in varchar2 default null,
                          p_to_bank_account_id in number default null, p_target_open_item_id in number default null,
                          p_request_key in varchar2 default null) return number is
    v AFD_FIN_VOUCHERS%rowtype; l_cur varchar2(3);
  begin
    AFD_FIN.assert_any(p_company_id, case when p_party_type = 'SUPPLIER' then 'CASHIER,AP_CLERK,ACCOUNTANT,FIN_CONTROLLER'
                                          when p_party_type = 'CUSTOMER' then 'CASHIER,AR_CLERK,ACCOUNTANT,FIN_CONTROLLER'
                                          else 'CASHIER,ACCOUNTANT,FIN_CONTROLLER' end);
    if nvl(p_amount, 0) <= 0 then AFD_CORE.fail('Enter a positive amount.'); end if;
    if p_date is null then AFD_CORE.fail('Enter the voucher date.'); end if;
    AFD_CORE.claim_request(p_request_key, 'FIN_VOUCHER_CREATE');
    if p_bank_account_id is not null then
      select max(currency_code) into l_cur from AFD_FIN_BANK_ACCOUNTS where bank_account_id = p_bank_account_id;
    end if;
    v.company_id := p_company_id; v.voucher_type := p_type; v.purpose := p_purpose; v.voucher_date := trunc(p_date);
    v.bank_account_id := p_bank_account_id; v.to_bank_account_id := p_to_bank_account_id; v.party_type := p_party_type;
    v.party_id := p_party_id; v.currency_code := upper(nvl(p_currency, nvl(l_cur, AFD_FIN.base_currency(p_company_id))));
    v.exchange_rate := case when v.currency_code = AFD_FIN.base_currency(p_company_id) then 1
                            else nvl(p_rate, AFD_CORE.fx_rate(p_company_id, v.currency_code, AFD_FIN.base_currency(p_company_id), p_date)) end;
    v.amount := p_amount; v.wht_section_id := p_wht_section_id; v.wht_amount := wht_amount(p_wht_section_id, p_amount, p_date);
    v.expense_account_id := p_expense_account_id; v.cost_center_id := p_cost_center_id; v.reference_no := p_reference;
    v.narration := p_narration; v.target_open_item_id := p_target_open_item_id;
    check_voucher(v);
    if p_target_open_item_id is not null then
      declare i AFD_FIN_OPEN_ITEMS%rowtype; begin
        select * into i from AFD_FIN_OPEN_ITEMS where open_item_id = p_target_open_item_id;
        if i.company_id <> p_company_id or i.party_type <> p_party_type or i.party_id <> p_party_id or i.currency_code <> v.currency_code then
          AFD_CORE.fail('The item to settle belongs to another party or currency.');
        end if;
      exception when no_data_found then AFD_CORE.fail('The item to settle was not found.');
      end;
    end if;
    AFD_FIN.enter;
    begin
      insert into AFD_FIN_VOUCHERS (company_id, voucher_type, purpose, voucher_date, bank_account_id, to_bank_account_id, party_type, party_id,
                                    currency_code, exchange_rate, amount, wht_section_id, wht_amount, expense_account_id, cost_center_id,
                                    target_open_item_id, reference_no, narration, source_module)
      values (v.company_id, v.voucher_type, v.purpose, v.voucher_date, v.bank_account_id, v.to_bank_account_id, v.party_type, v.party_id,
              v.currency_code, v.exchange_rate, v.amount, v.wht_section_id, v.wht_amount, v.expense_account_id, v.cost_center_id,
              v.target_open_item_id, v.reference_no, v.narration, 'FINANCE')
      returning voucher_id into v.voucher_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    AFD_FIN.hist(p_company_id, vdoc(p_type), v.voucher_id, '#' || v.voucher_id, 'CREATED', null, 'DRAFT', p_purpose);
    return v.voucher_id;
  end;

  procedure voucher_set_bank(p_voucher_id in number, p_bank_account_id in number, p_date in date default null, p_rate in number default null) is
    v AFD_FIN_VOUCHERS%rowtype := vch(p_voucher_id, true);
  begin
    AFD_FIN.assert_any(v.company_id, 'CASHIER,ACCOUNTANT,FIN_CONTROLLER');
    if v.doc_status not in ('DRAFT','REJECTED') then AFD_CORE.fail('Only a draft voucher can be changed.'); end if;
    v.bank_account_id := p_bank_account_id;
    v.voucher_date := nvl(trunc(p_date), v.voucher_date);
    if p_rate is not null and v.currency_code <> AFD_FIN.base_currency(v.company_id) then v.exchange_rate := p_rate; end if;
    check_voucher(v);
    AFD_FIN.enter;
    begin
      update AFD_FIN_VOUCHERS set bank_account_id = v.bank_account_id, voucher_date = v.voucher_date, exchange_rate = v.exchange_rate
       where voucher_id = v.voucher_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
  end;

  procedure confirm_purchase_advance(v in AFD_FIN_VOUCHERS%rowtype) is
  begin
    if v.source_module = 'PURCHASE' and v.source_doc_type = 'SUPPLIER_ADVANCE' then
      if AFD_CORE.has_access(v.company_id, 'ADMIN', 'PURCHASE') then
        begin
          AFD_PUR_AP.advance_confirm_paid(v.source_doc_id, v.amount, v.voucher_no);
          return;
        exception when others then
          AFD_CORE.notify(v.company_id, 'FINANCE', 'Confirm advance payment', 'Voucher ' || v.voucher_no || ' paid the supplier advance; '
                          || 'Purchase could not record it automatically (' || substr(sqlerrm, 1, 200) || ').',
                          p_capability => 'ADMIN', p_doc_type => 'SUPPLIER_ADVANCE', p_doc_id => v.source_doc_id);
          return;
        end;
      end if;
      AFD_CORE.notify(v.company_id, 'FINANCE', 'Confirm advance payment', 'Voucher ' || v.voucher_no || ' recorded the payment of supplier advance '
                      || '#' || v.source_doc_id || '. A Purchase administrator confirms it as paid in Purchase.',
                      p_capability => 'ADMIN', p_doc_type => 'SUPPLIER_ADVANCE', p_doc_id => v.source_doc_id);
    end if;
  end;

  procedure post_voucher(p_voucher_id in number) is
    v AFD_FIN_VOUCHERS%rowtype := vch(p_voucher_id, true); b AFD_FIN_BANK_ACCOUNTS%rowtype; l_j number; l_line number;
    l_base number; l_wht_base number; l_bank_base number; l_ctl number; l_role varchar2(30); l_item number; l_kind varchar2(14);
    l_sign number; l_no varchar2(30); l_alloc number; l_settled number; l_doc_type varchar2(30); l_doc_id number;
    l_wht AFD_FIN_WHT_SECTIONS%rowtype;
  begin
    if v.doc_status not in ('DRAFT','APPROVED') then AFD_CORE.fail('The voucher is ' || lower(v.doc_status) || '.'); end if;
    if v.bank_account_id is null then AFD_CORE.fail('Choose the bank or cash account.'); end if;
    check_voucher(v);
    select * into b from AFD_FIN_BANK_ACCOUNTS where bank_account_id = v.bank_account_id;
    v.voucher_no := nvl(v.voucher_no, AFD_CORE.next_doc_no(v.company_id, vdoc(v.voucher_type), v.voucher_date, v.branch_id));
    l_base := AFD_FIN.round_base(v.company_id, v.amount * v.exchange_rate);
    l_wht_base := AFD_FIN.round_base(v.company_id, v.wht_amount * v.exchange_rate);
    l_bank_base := l_base - l_wht_base;
    if v.wht_section_id is not null then select * into l_wht from AFD_FIN_WHT_SECTIONS where wht_section_id = v.wht_section_id; end if;
    l_j := AFD_FIN_GL.new_journal(v.company_id, 'VOUCHER', v.voucher_date, v.currency_code, v.exchange_rate,
                                  substr(initcap(lower(v.voucher_type)) || ' ' || v.voucher_no || nvl2(v.narration, ': ' || v.narration, ''), 1, 400),
                                  'FINANCE', vdoc(v.voucher_type), v.voucher_id, v.voucher_no, 'VCH:' || v.voucher_id, v.source_event_id, v.branch_id);
    -- control or expense side
    if v.purpose in ('SETTLEMENT','ON_ACCOUNT','ADVANCE','REFUND') then
      l_role := case when v.purpose = 'ADVANCE' then case v.party_type when 'SUPPLIER' then 'SUPPLIER_ADVANCE' else 'CUSTOMER_ADVANCE' end
                     else case v.party_type when 'SUPPLIER' then 'AP_CONTROL' else 'AR_CONTROL' end end;
      l_ctl := AFD_FIN.account(v.company_id, l_role, v.voucher_date, p_party_type => v.party_type, p_party_id => v.party_id);
      l_kind := case v.purpose when 'ADVANCE' then 'ADVANCE' when 'REFUND' then 'REFUND'
                               else case v.voucher_type when 'PAYMENT' then 'PAYMENT' else 'RECEIPT' end end;
      -- item sign: a payment to a supplier / receipt from a customer reduces what is owed (negative item); a refund adds to it
      l_sign := case when v.purpose = 'REFUND' then 1 else -1 end;
      l_doc_type := case when v.source_doc_type = 'SUPPLIER_ADVANCE' then 'SUPPLIER_ADVANCE' else vdoc(v.voucher_type) end;
      l_doc_id := case when v.source_doc_type = 'SUPPLIER_ADVANCE' then v.source_doc_id else v.voucher_id end;
      l_item := new_open_item(v.company_id, v.party_type, v.party_id, l_kind, l_doc_type, l_doc_id, v.voucher_no, v.voucher_date, v.voucher_date,
                              v.currency_code, v.exchange_rate, l_sign * v.amount, l_sign * l_base, l_ctl, l_j);
      -- the control account moves by the gross amount: debit for payments (supplier) and refunds paid; credit for receipts
      l_line := AFD_FIN_GL.line_signed(l_j, l_ctl, case v.voucher_type when 'PAYMENT' then l_base else -l_base end,
                                       AFD_FIN_APAR.party_label(v.party_type, v.party_id), l_role, v.party_type, v.party_id,
                                       p_open_item_id => l_item, p_amount_txn => v.amount);
    elsif v.purpose in ('EXPENSE','INCOME') then
      l_line := AFD_FIN_GL.line_signed(l_j, v.expense_account_id, case v.voucher_type when 'RECEIPT' then -l_base else l_base end,
                                       v.narration, p_cost_center_id => v.cost_center_id, p_amount_txn => v.amount);
    else -- TRANSFER
      select account_ref_id into l_ctl from AFD_FIN_BANK_ACCOUNTS where bank_account_id = v.to_bank_account_id;
      l_line := AFD_FIN_GL.line_signed(l_j, l_ctl, l_base, 'Transfer in', p_amount_txn => v.amount);
    end if;
    -- withholding
    if l_wht_base > 0 then
      l_line := AFD_FIN_GL.line_signed(l_j, AFD_FIN.account(v.company_id, case v.voucher_type when 'PAYMENT' then 'TDS_PAYABLE' else 'TDS_RECEIVABLE' end,
                                                            v.voucher_date),
                                       case v.voucher_type when 'PAYMENT' then -l_wht_base else l_wht_base end,
                                       'TDS ' || l_wht.section_code, case v.voucher_type when 'PAYMENT' then 'TDS_PAYABLE' else 'TDS_RECEIVABLE' end,
                                       p_amount_txn => v.wht_amount);
    end if;
    -- bank side: money out for payments, petty cash and transfers; money in for receipts
    l_line := AFD_FIN_GL.line_signed(l_j, b.account_ref_id, case when v.voucher_type = 'RECEIPT' then l_bank_base else -l_bank_base end,
                                     b.account_name || nvl2(v.reference_no, ' ref ' || v.reference_no, ''), p_amount_txn => v.amount - v.wht_amount);
    l_no := AFD_FIN_GL.post_system(l_j);
    AFD_FIN.enter;
    begin
      update AFD_FIN_VOUCHERS set doc_status = 'POSTED', voucher_no = v.voucher_no, journal_id = l_j, posted_by = AFD_CORE.app_user,
             posted_at = systimestamp, approved_by = case when doc_status = 'APPROVED' then approved_by end
       where voucher_id = v.voucher_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    v.doc_status := 'POSTED';
    AFD_FIN.hist(v.company_id, vdoc(v.voucher_type), v.voucher_id, v.voucher_no, 'POSTED', null, 'POSTED', l_no);
    -- settlement
    if l_item is not null and v.purpose in ('SETTLEMENT','REFUND') then
      if v.target_open_item_id is not null then
        if l_sign < 0 then l_alloc := allocate_internal(v.target_open_item_id, l_item, null, v.voucher_date);
        else l_alloc := allocate_internal(l_item, v.target_open_item_id, null, v.voucher_date); end if;
      end if;
      if v.purpose = 'SETTLEMENT' then l_settled := auto_allocate(l_item); end if;
    end if;
    if v.source_event_id is not null then AFD_FIN_ENG.voucher_posted(v.voucher_id); end if;
    confirm_purchase_advance(v);
  end;

  function needs_approval(v in AFD_FIN_VOUCHERS%rowtype) return boolean is
    s AFD_FIN_SETTINGS%rowtype := AFD_FIN.settings(v.company_id); l_base number;
  begin
    if v.voucher_type = 'RECEIPT' then return false; end if;
    l_base := AFD_FIN.round_base(v.company_id, v.amount * v.exchange_rate);
    return s.voucher_approval = 'ALWAYS' or (s.voucher_approval = 'ABOVE' and l_base > s.voucher_approval_amount);
  end;

  function voucher_submit(p_voucher_id in number, p_request_key in varchar2 default null) return varchar2 is
    v AFD_FIN_VOUCHERS%rowtype := vch(p_voucher_id, true);
  begin
    AFD_FIN.assert_any(v.company_id, 'CASHIER,AP_CLERK,AR_CLERK,ACCOUNTANT,FIN_CONTROLLER');
    if v.doc_status not in ('DRAFT','REJECTED') then AFD_CORE.fail('Only a draft voucher can be submitted.'); end if;
    if v.bank_account_id is null then AFD_CORE.fail('Choose the bank or cash account.'); end if;
    AFD_CORE.claim_request(p_request_key, 'FIN_VOUCHER_SUBMIT');
    check_voucher(v);
    AFD_FIN.assert_open(v.company_id, v.voucher_date);
    if needs_approval(v) then
      v.voucher_no := nvl(v.voucher_no, AFD_CORE.next_doc_no(v.company_id, vdoc(v.voucher_type), v.voucher_date, v.branch_id));
      AFD_FIN.enter;
      begin
        update AFD_FIN_VOUCHERS set doc_status = 'SUBMITTED', voucher_no = v.voucher_no, submitted_by = AFD_CORE.app_user where voucher_id = v.voucher_id;
        AFD_CORE.approval_start(v.company_id, AFD_FIN.c_module, vdoc(v.voucher_type), v.voucher_id, v.voucher_no,
                                AFD_FIN.round_base(v.company_id, v.amount * v.exchange_rate), AFD_FIN.base_currency(v.company_id), v.branch_id);
      exception when others then AFD_FIN.leave; raise;
      end;
      AFD_FIN.leave;
      AFD_FIN.hist(v.company_id, vdoc(v.voucher_type), v.voucher_id, v.voucher_no, 'SUBMITTED', v.doc_status, 'SUBMITTED');
      return 'SUBMITTED';
    end if;
    post_voucher(v.voucher_id);
    return 'POSTED';
  end;

  procedure voucher_decided(p_voucher_id in number, p_result in varchar2, p_comments in varchar2) accessible by (package AFD_FIN_GL) is
    v AFD_FIN_VOUCHERS%rowtype := vch(p_voucher_id, true);
  begin
    if v.doc_status <> 'SUBMITTED' then AFD_CORE.fail('The voucher is not awaiting approval.'); end if;
    AFD_FIN.enter;
    begin
      update AFD_FIN_VOUCHERS set doc_status = case p_result when 'APPROVED' then 'APPROVED' else 'REJECTED' end,
             approved_by = case p_result when 'APPROVED' then AFD_CORE.app_user end
       where voucher_id = v.voucher_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    AFD_FIN.hist(v.company_id, vdoc(v.voucher_type), v.voucher_id, v.voucher_no, p_result, 'SUBMITTED', p_result, p_comments);
    if p_result = 'APPROVED' then post_voucher(v.voucher_id); end if;
  end;

  procedure voucher_cancel(p_voucher_id in number, p_reason in varchar2) is
    v AFD_FIN_VOUCHERS%rowtype := vch(p_voucher_id, true);
  begin
    AFD_FIN.assert_any(v.company_id, 'CASHIER,AP_CLERK,AR_CLERK,ACCOUNTANT,FIN_CONTROLLER');
    if v.doc_status not in ('DRAFT','REJECTED','SUBMITTED') then AFD_CORE.fail('Only an unposted voucher can be cancelled.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason.'); end if;
    AFD_FIN.enter;
    begin
      update AFD_FIN_VOUCHERS set doc_status = 'CANCELLED', narration = substr(narration || ' | Cancelled: ' || p_reason, 1, 400)
       where voucher_id = v.voucher_id;
      AFD_CORE.approval_cancel(vdoc(v.voucher_type), v.voucher_id);
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    AFD_FIN.hist(v.company_id, vdoc(v.voucher_type), v.voucher_id, nvl(v.voucher_no, '#' || v.voucher_id), 'CANCELLED', v.doc_status, 'CANCELLED', p_reason);
    if v.source_event_id is not null then AFD_FIN_ENG.voucher_cancelled(v.voucher_id); end if;
  end;

  procedure voucher_reverse(p_voucher_id in number, p_date in date, p_reason in varchar2) is
    v AFD_FIN_VOUCHERS%rowtype := vch(p_voucher_id, true); l_j number; l_item number;
  begin
    AFD_FIN.assert_any(v.company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    if v.doc_status <> 'POSTED' then AFD_CORE.fail('Only a posted voucher can be reversed.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason.'); end if;
    select count(*) into l_item from AFD_FIN_BANK_STMT_LINES s join AFD_FIN_JOURNAL_LINES l on l.line_id = s.matched_line_id
     where l.journal_id = v.journal_id;
    if l_item > 0 then AFD_CORE.fail('The voucher is matched to a bank statement line. Unmatch it first.'); end if;
    select max(open_item_id) into l_item from AFD_FIN_OPEN_ITEMS where journal_id = v.journal_id and item_status <> 'CANCELLED';
    if l_item is not null then
      for a in (select allocation_id from AFD_FIN_ALLOCATIONS where (pos_item_id = l_item or neg_item_id = l_item) and alloc_status = 'ACTIVE'
                 order by allocation_id desc) loop
        unallocate_internal(a.allocation_id, p_date, 'Voucher ' || v.voucher_no || ' reversed');
      end loop;
      cancel_open_item(l_item);
    end if;
    l_j := AFD_FIN_GL.reverse_internal(v.journal_id, nvl(p_date, trunc(sysdate)), 'Voucher ' || v.voucher_no || ' reversed: ' || p_reason);
    AFD_FIN.enter;
    begin
      update AFD_FIN_VOUCHERS set doc_status = 'REVERSED' where voucher_id = v.voucher_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    AFD_FIN.hist(v.company_id, vdoc(v.voucher_type), v.voucher_id, v.voucher_no, 'REVERSED', 'POSTED', 'REVERSED', p_reason);
  end;
end AFD_FIN_APAR;
/
