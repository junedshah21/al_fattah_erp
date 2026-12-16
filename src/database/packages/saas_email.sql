create or replace package saas_email authid definer as
  /* Branded transactional email: versioned templates, encrypted idempotent queue with retry,
     provider adapter (APEX_MAIL or LOG_ONLY). Status vocabulary is deliberately honest:
       HANDED_OFF = accepted by APEX_MAIL for delivery (NOT proof of inbox delivery)
       SIMULATED  = LOG_ONLY provider, nothing was sent
     Bodies are encrypted at rest; messages containing one-time codes are purged after hand-off. */
  function enqueue(p_template_code   in varchar2,
                   p_to              in varchar2,
                   p_params          in json_object_t,
                   p_language        in varchar2 default 'en',
                   p_tenant_id       in number   default null,
                   p_user_id         in number   default null,
                   p_idempotency_key in varchar2 default null,
                   p_priority        in pls_integer default 5,
                   p_ttl_minutes     in pls_integer default null) return number;
  procedure process_queue(p_batch in pls_integer default 50);
  procedure purge(p_days in pls_integer default null);
  function preview_html(p_template_code in varchar2, p_language in varchar2 default 'en') return clob;
  function provider return varchar2;
end saas_email;
/
create or replace package body saas_email as

  function provider return varchar2 is
  begin
    return upper(saas_util.setting('EMAIL_PROVIDER', 'LOG_ONLY'));
  end provider;

  procedure log_event(p_email_id in number, p_event in varchar2, p_detail in varchar2 default null) is
  begin
    -- same transaction as the queue change it describes (an autonomous insert would wait on the uncommitted parent row)
    insert into saas_email_logs (email_id, event_type, detail, logged_at)
    values (p_email_id, p_event, substr(p_detail, 1, 1000), saas_util.utc_now);
  end log_event;

  function layout_html(p_heading in varchar2, p_body in clob, p_cta_label in varchar2, p_has_cta in boolean) return clob is
    l_out clob;
  begin
    -- Table-based, inline-styled layout for broad mail-client support. Colours follow the brand palette.
    l_out := to_clob('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">'
      || '<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light dark">'
      || '<title>' || dbms_xmlgen.convert(p_heading) || '</title></head>'
      || '<body style="margin:0;padding:0;background:#F4F7FA;font-family:Inter,Segoe UI,Arial,sans-serif;color:#334155;">'
      || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F4F7FA;padding:24px 0;"><tr><td align="center">'
      || '<table role="presentation" width="600" cellpadding="0" cellspacing="0" style="max-width:600px;width:100%;background:#FFFFFF;border-radius:14px;overflow:hidden;border:1px solid #E2E8F0;">'
      || '<tr><td style="background:#101B2D;padding:22px 32px;">'
      || '<table role="presentation" cellpadding="0" cellspacing="0"><tr>'
      || '<td style="width:40px;height:40px;border-radius:10px;background:#167E70;color:#FFFFFF;font-weight:700;font-size:16px;text-align:center;vertical-align:middle;letter-spacing:.5px;">AF</td>'
      || '<td style="padding-left:12px;color:#FFFFFF;font-size:17px;font-weight:600;">Al Fattah ERP</td>'
      || '</tr></table></td></tr>'
      || '<tr><td style="height:4px;background:#32C7AF;line-height:4px;font-size:0;">&nbsp;</td></tr>'
      || '<tr><td style="padding:32px;">'
      || '<h1 style="margin:0 0 16px 0;font-size:22px;line-height:1.3;color:#101B2D;">' || dbms_xmlgen.convert(p_heading) || '</h1>'
      || '<div style="font-size:15px;line-height:1.6;color:#334155;">');
    dbms_lob.append(l_out, p_body);
    if p_has_cta then
      dbms_lob.append(l_out, to_clob('</div><p style="margin:28px 0 8px 0;"><a href="#ACTION_URL#" '
        || 'style="display:inline-block;background:#167E70;color:#FFFFFF;text-decoration:none;font-weight:600;padding:12px 22px;border-radius:10px;">'
        || dbms_xmlgen.convert(p_cta_label) || '</a></p><div>'));
    end if;
    dbms_lob.append(l_out, to_clob('</div></td></tr>'
      || '<tr><td style="padding:20px 32px;background:#F8FAFC;border-top:1px solid #E2E8F0;font-size:12px;line-height:1.6;color:#64748B;">'
      || 'You received this message because of activity on your Al Fattah ERP account. '
      || 'If you did not expect it, you can ignore it or contact support.<br>'
      || 'One Platform. Limitless Possibilities.'
      || '</td></tr></table></td></tr></table></body></html>'));
    return l_out;
  end layout_html;

  function load_template(p_code in varchar2, p_language in varchar2) return saas_email_templates%rowtype is
    l_row saas_email_templates%rowtype;
  begin
    select * into l_row
      from (select * from saas_email_templates
             where template_code = upper(p_code) and status = 'ACTIVE' and language_code in (p_language, 'en')
             order by case when language_code = p_language then 0 else 1 end, version_no desc)
     where rownum = 1;
    return l_row;
  exception when no_data_found then
    saas_util.raise_error('EML-001', p_code);
  end load_template;

  function enqueue(p_template_code   in varchar2,
                   p_to              in varchar2,
                   p_params          in json_object_t,
                   p_language        in varchar2 default 'en',
                   p_tenant_id       in number   default null,
                   p_user_id         in number   default null,
                   p_idempotency_key in varchar2 default null,
                   p_priority        in pls_integer default 5,
                   p_ttl_minutes     in pls_integer default null) return number is
    l_tpl     saas_email_templates%rowtype;
    l_params  json_object_t := coalesce(p_params, json_object_t());
    l_html    clob;
    l_text    clob;
    l_subject varchar2(4000);
    l_id      number;
  begin
    if not saas_util.is_valid_email(p_to) then
      saas_util.raise_error('VAL-002');
    end if;
    if p_idempotency_key is not null then
      begin
        select email_id into l_id from saas_email_queue where idempotency_key = p_idempotency_key;
        return l_id;                                    -- already queued: idempotent
      exception when no_data_found then null;
      end;
    end if;
    l_tpl := load_template(p_template_code, nvl(p_language, 'en'));
    if not l_params.has('APP_NAME') then l_params.put('APP_NAME', 'Al Fattah ERP'); end if;
    if not l_params.has('SUPPORT_EMAIL') then l_params.put('SUPPORT_EMAIL', saas_util.setting('SUPPORT_EMAIL', 'support@example.invalid')); end if;
    if not l_params.has('ACTION_URL') then l_params.put('ACTION_URL', saas_util.setting('APP_BASE_URL', 'https://example.invalid/')); end if;

    l_subject := dbms_lob.substr(saas_util.render_placeholders(to_clob(l_tpl.subject), l_params, false), 300, 1);
    l_html := saas_util.render_placeholders(
                layout_html(dbms_lob.substr(saas_util.render_placeholders(to_clob(l_tpl.heading), l_params, false), 300, 1),
                            l_tpl.body_html, l_tpl.cta_label, l_tpl.cta_label is not null),
                l_params, true);
    l_text := saas_util.render_placeholders(l_tpl.body_text, l_params, false)
              || chr(10) || chr(10) || '--' || chr(10) || 'Al Fattah ERP - One Platform. Limitless Possibilities.';

    insert into saas_email_queue (idempotency_key, template_code, language_code, tenant_id, user_id, to_address, subject,
                                  body_html_enc, body_text_enc, contains_secret, priority, attempts,
                                  max_attempts, next_attempt_at, expires_at, provider_code, created_at, status)
    values (coalesce(p_idempotency_key, 'AUTO-' || rawtohex(sys_guid())),   -- one-off messages get a unique key
            l_tpl.template_code, l_tpl.language_code, p_tenant_id, p_user_id, lower(trim(p_to)), l_subject,
            saas_crypto.encrypt_clob(l_html), saas_crypto.encrypt_clob(l_text), l_tpl.is_sensitive, p_priority, 0,
            nvl(saas_util.setting_num('EMAIL_MAX_ATTEMPTS'), 5), saas_util.utc_now,
            case when p_ttl_minutes is not null then saas_util.utc_now + numtodsinterval(p_ttl_minutes, 'MINUTE') end,
            provider, saas_util.utc_now, 'QUEUED')
    returning email_id into l_id;
    log_event(l_id, 'QUEUED', l_tpl.template_code);
    return l_id;
  end enqueue;

  procedure send_one(p_row in saas_email_queue%rowtype) is
    l_provider varchar2(30) := provider;
    l_html clob;
    l_text clob;
    l_ref  number;
  begin
    if p_row.expires_at is not null and p_row.expires_at < saas_util.utc_now then
      update saas_email_queue
         set status = 'CANCELLED', last_error = 'Expired before hand-off', body_html_enc = null, body_text_enc = null,
             purged_at = saas_util.utc_now
       where email_id = p_row.email_id;
      log_event(p_row.email_id, 'EXPIRED');
      return;
    end if;

    if l_provider = 'APEX_MAIL' then
      l_html := saas_crypto.decrypt_clob(p_row.body_html_enc);
      l_text := saas_crypto.decrypt_clob(p_row.body_text_enc);
      -- Dynamic call keeps the package compilable when APEX_MAIL is not granted; requires an APEX
      -- workspace context in background jobs (EMAIL_APEX_WORKSPACE) and configured instance SMTP settings.
      execute immediate q'[
        begin
          if apex_application.g_flow_id is null and :ws is not null then
            apex_util.set_workspace(p_workspace => :ws);
          end if;
          :ref := apex_mail.send(p_to => :to_addr, p_from => :from_addr, p_body => :txt, p_body_html => :html, p_subj => :subj);
        end;]'
        using in saas_util.setting('EMAIL_APEX_WORKSPACE'), out l_ref, in p_row.to_address,
              in saas_util.setting('EMAIL_FROM_ADDRESS', 'no-reply@example.invalid'), in l_text, in l_html, in p_row.subject;
      update saas_email_queue
         set status = 'HANDED_OFF', handed_off_at = saas_util.utc_now, provider_code = 'APEX_MAIL',
             provider_ref = to_char(l_ref), attempts = attempts + 1, last_error = null
       where email_id = p_row.email_id;
      log_event(p_row.email_id, 'HANDED_OFF', 'apex_mail id ' || l_ref);
    elsif l_provider = 'LOG_ONLY' then
      update saas_email_queue
         set status = 'SIMULATED', handed_off_at = saas_util.utc_now, provider_code = 'LOG_ONLY', attempts = attempts + 1
       where email_id = p_row.email_id;
      log_event(p_row.email_id, 'SIMULATED', 'LOG_ONLY provider: message was not sent');
    else
      saas_util.raise_error('EML-002', l_provider);
    end if;

    if p_row.contains_secret = 'Y' then
      update saas_email_queue
         set body_html_enc = null, body_text_enc = null, purged_at = saas_util.utc_now
       where email_id = p_row.email_id;
    end if;
  end send_one;

  procedure process_queue(p_batch in pls_integer default 50) is
    l_err varchar2(1000);
    l_row saas_email_queue%rowtype;
  begin
    for c in (select email_id from saas_email_queue
               where status = 'QUEUED' and next_attempt_at <= saas_util.utc_now
               order by priority, email_id
               fetch first p_batch rows only) loop
      begin
        select * into l_row from saas_email_queue where email_id = c.email_id and status = 'QUEUED' for update skip locked;
      exception when no_data_found then
        continue;
      end;
      begin
        savepoint before_send;
        update saas_email_queue set status = 'SENDING' where email_id = l_row.email_id;
        send_one(l_row);
        commit;
      exception when others then
        l_err := substr(sqlerrm, 1, 1000);
        rollback to before_send;
        update saas_email_queue
           set attempts = attempts + 1,
               last_error = l_err,
               status = case when attempts + 1 >= max_attempts then 'FAILED' else 'QUEUED' end,
               next_attempt_at = saas_util.utc_now + numtodsinterval(least(power(2, attempts + 1), 240), 'MINUTE')
         where email_id = l_row.email_id;
        log_event(l_row.email_id, 'ERROR', l_err);
        commit;
      end;
    end loop;
    if provider = 'APEX_MAIL' then
      begin
        execute immediate 'begin apex_mail.push_queue; end;';
      exception when others then
        l_err := saas_error.log_error('EMAIL_PUSH_QUEUE', 'APEX_MAIL.PUSH_QUEUE failed', substr(sqlerrm, 1, 1000), 'WARNING');
      end;
    end if;
  end process_queue;

  procedure purge(p_days in pls_integer default null) is
    l_days pls_integer := coalesce(p_days, saas_util.setting_num('EMAIL_RETENTION_DAYS'), 90);
  begin
    update saas_email_queue
       set body_html_enc = null, body_text_enc = null, purged_at = saas_util.utc_now
     where purged_at is null
       and status in ('HANDED_OFF', 'SIMULATED', 'FAILED', 'CANCELLED')
       and created_at < saas_util.utc_now - numtodsinterval(least(l_days, 30), 'DAY');
    delete from saas_email_logs where logged_at < saas_util.utc_now - numtodsinterval(l_days, 'DAY');
    delete from saas_email_queue
     where created_at < saas_util.utc_now - numtodsinterval(l_days, 'DAY')
       and status in ('HANDED_OFF', 'SIMULATED', 'FAILED', 'CANCELLED');
  end purge;

  function preview_html(p_template_code in varchar2, p_language in varchar2 default 'en') return clob is
    l_tpl saas_email_templates%rowtype := load_template(p_template_code, p_language);
    l_params json_object_t := json_object_t();
  begin
    l_params.put('USER_NAME', 'Sample User');
    l_params.put('ORG_NAME', 'Sample Organization');
    l_params.put('OTP_CODE', '------');               -- previews never contain real codes
    l_params.put('EXPIRY_MINUTES', '5');
    l_params.put('APP_NAME', 'Al Fattah ERP');
    l_params.put('ACTION_URL', saas_util.setting('APP_BASE_URL', 'https://example.invalid/'));
    return saas_util.render_placeholders(layout_html(l_tpl.heading, l_tpl.body_html, l_tpl.cta_label, l_tpl.cta_label is not null),
                                         l_params, true);
  end preview_html;

end saas_email;
/
