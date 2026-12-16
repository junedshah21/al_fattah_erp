create or replace package saas_error authid definer as
  /* Application-level APEX error handling function. Shows friendly, translatable messages for
     known [AF:xxx] errors and a reference code for everything else; full technical detail is kept
     only in SAAS_ERROR_LOG (platform-admin view). Constraint names are mapped to messages. */
  function handle(p_error in apex_error.t_error) return apex_error.t_error_result;
  function log_error(p_code in varchar2, p_public in varchar2, p_detail in varchar2, p_severity in varchar2 default 'ERROR') return varchar2;
  /* Friendly text for an exception caught in page code (validations returning error text):
     [AF:xxx] errors map to SAAS_MESSAGES; anything else is logged and shown as a reference code. */
  function message_for(p_sqlcode in number, p_sqlerrm in varchar2, p_backtrace in varchar2 default null) return varchar2;
end saas_error;
/
create or replace package body saas_error as

  function log_error(p_code in varchar2, p_public in varchar2, p_detail in varchar2, p_severity in varchar2 default 'ERROR') return varchar2 is
    pragma autonomous_transaction;
    l_ref varchar2(20) := 'ERR-' || upper(substr(rawtohex(saas_crypto.random_bytes(4)), 1, 8));
  begin
    insert into saas_error_log (reference_code, occurred_at, severity, tenant_id, user_id, app_id, page_id,
                                component, error_code, public_message, internal_detail, status)
    values (l_ref, saas_util.utc_now, p_severity, saas_ctx.tenant_id, saas_ctx.user_id,
            to_number(sys_context('APEX$SESSION', 'APP_ID')), to_number(sys_context('APEX$SESSION', 'APP_PAGE_ID')),
            null, p_code, substr(p_public, 1, 1000), substr(p_detail, 1, 4000), 'OPEN');
    commit;
    return l_ref;
  exception when others then
    rollback;
    return l_ref;
  end log_error;

  function constraint_message(p_constraint in varchar2) return varchar2 is
    l_name varchar2(128) := upper(regexp_substr(p_constraint, '[^.]+$'));
  begin
    if l_name is null then return null; end if;
    if l_name like '%\_UK%' escape '\' then return saas_util.msg('VAL-004'); end if;
    if l_name like '%\_FK%' escape '\' then return saas_util.msg('VAL-005'); end if;
    if l_name like '%\_CK%' escape '\' then return saas_util.msg('VAL-006'); end if;
    return null;
  end constraint_message;

  function message_for(p_sqlcode in number, p_sqlerrm in varchar2, p_backtrace in varchar2 default null) return varchar2 is
    l_code varchar2(30) := saas_util.error_code_of(p_sqlerrm);
  begin
    if l_code is not null then
      if l_code like 'SEC-%' then
        return saas_util.msg('ERR-001', log_error(l_code, null, p_sqlerrm || chr(10) || p_backtrace, 'WARNING'));
      end if;
      return saas_util.friendly_message(p_sqlerrm);
    end if;
    return saas_util.msg('ERR-001', log_error('ORA' || p_sqlcode, null, p_sqlerrm || chr(10) || p_backtrace));
  end message_for;

  function handle(p_error in apex_error.t_error) return apex_error.t_error_result is
    l_result apex_error.t_error_result;
    l_code   varchar2(30);
    l_friendly varchar2(4000);
    l_ref    varchar2(20);
  begin
    l_result := apex_error.init_error_result(p_error => p_error);
    if p_error.is_internal_error then
      if p_error.apex_error_code not like 'APEX.SESSION%' and p_error.apex_error_code not like 'APEX.AUTHORIZATION%' then
        l_ref := log_error(p_error.apex_error_code, p_error.message,
                           p_error.message || ' | ' || p_error.additional_info || ' | ' || p_error.ora_sqlerrm);
        l_result.message := saas_util.msg('ERR-001', l_ref);
        l_result.additional_info := null;
      end if;
      return l_result;
    end if;
    if p_error.ora_sqlcode is not null then
      l_code := saas_util.error_code_of(p_error.ora_sqlerrm);
      if l_code is not null then
        l_friendly := saas_util.friendly_message(p_error.ora_sqlerrm);
        l_result.message := l_friendly;
        if l_code like 'SEC-%' then
          l_ref := log_error(l_code, l_friendly, p_error.ora_sqlerrm || chr(10) || p_error.error_backtrace, 'WARNING');
        end if;
      elsif p_error.ora_sqlcode in (-1, -2091, -2290, -2291, -2292) then
        l_result.message := coalesce(
          constraint_message(apex_error.extract_constraint_name(p_error => p_error)), saas_util.msg('VAL-006'));
      else
        l_ref := log_error('ORA' || p_error.ora_sqlcode, null, p_error.ora_sqlerrm || chr(10) || p_error.error_backtrace);
        l_result.message := saas_util.msg('ERR-001', l_ref);
      end if;
      l_result.additional_info := null;
    end if;
    if l_result.page_item_name is null and l_result.column_alias is null then
      apex_error.auto_set_associated_item(p_error => p_error, p_error_result => l_result);
    end if;
    return l_result;
  end handle;

end saas_error;
/
