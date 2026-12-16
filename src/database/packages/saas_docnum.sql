create or replace package saas_docnum authid definer as
  /* Gap-free-per-transaction document numbering from CFG_DOCUMENT_SEQUENCES.
     The row is locked FOR UPDATE, so concurrent callers serialize per (company, branch, document type);
     numbers are consumed only when the caller's transaction commits. */
  function next_number(p_document_type in varchar2, p_branch_id in number default null, p_date in date default null) return varchar2;
  function preview(p_sequence_id in number, p_date in date default null) return varchar2;
end saas_docnum;
/
create or replace package body saas_docnum as

  function period_key(p_rule in varchar2, p_date in date, p_fy_start in number) return varchar2 is
  begin
    return case p_rule
             when 'MONTHLY' then to_char(p_date, 'YYYYMM')
             when 'CALENDAR_YEAR' then to_char(p_date, 'YYYY')
             when 'FISCAL_YEAR' then to_char(add_months(p_date, -(nvl(p_fy_start, 1) - 1)), 'YYYY')
             else 'ALL'
           end;
  end period_key;

  function format(p_seq in cfg_document_sequences%rowtype, p_value in number, p_date in date) return varchar2 is
    l_num varchar2(40) := lpad(p_value, nvl(p_seq.padding, 5), '0');
    l_out varchar2(200) := nvl(p_seq.format_mask, '{PREFIX}{YYYY}-{NUM}{SUFFIX}');
  begin
    l_out := replace(l_out, '{PREFIX}', p_seq.prefix);
    l_out := replace(l_out, '{SUFFIX}', p_seq.suffix);
    l_out := replace(l_out, '{YYYY}', to_char(p_date, 'YYYY'));
    l_out := replace(l_out, '{YY}', to_char(p_date, 'YY'));
    l_out := replace(l_out, '{MM}', to_char(p_date, 'MM'));
    l_out := replace(l_out, '{NUM}', l_num);
    return l_out;
  end format;

  function next_number(p_document_type in varchar2, p_branch_id in number default null, p_date in date default null) return varchar2 is
    l_seq  cfg_document_sequences%rowtype;
    l_date date := coalesce(p_date, trunc(sys_extract_utc(systimestamp)));
    l_fy   number;
    l_key  varchar2(20);
    l_val  number;
  begin
    begin
      select * into l_seq from cfg_document_sequences
       where tenant_id = saas_ctx.tenant_id and company_id = saas_ctx.company_id and document_type = p_document_type
         and branch_key = nvl(p_branch_id, 0) and status = 'ACTIVE'
         for update;
    exception when no_data_found then
      select * into l_seq from cfg_document_sequences
       where tenant_id = saas_ctx.tenant_id and company_id = saas_ctx.company_id and document_type = p_document_type
         and branch_key = 0 and status = 'ACTIVE'
         for update;
    end;
    select fy_start_month into l_fy from saas_companies where company_id = l_seq.company_id;
    l_key := period_key(l_seq.reset_rule, l_date, l_fy);
    l_val := case when nvl(l_seq.current_period_key, l_key) <> l_key then 1 else nvl(l_seq.current_value, 0) + 1 end;
    update cfg_document_sequences set current_value = l_val, current_period_key = l_key where sequence_id = l_seq.sequence_id;
    return format(l_seq, l_val, l_date);
  exception when no_data_found then
    saas_util.raise_error('VAL-008', p_document_type);
  end next_number;

  function preview(p_sequence_id in number, p_date in date default null) return varchar2 is
    l_seq cfg_document_sequences%rowtype;
  begin
    select * into l_seq from cfg_document_sequences where sequence_id = p_sequence_id and tenant_id = saas_ctx.tenant_id;
    return format(l_seq, nvl(l_seq.current_value, 0) + 1, coalesce(p_date, trunc(sysdate)));
  end preview;

end saas_docnum;
/
