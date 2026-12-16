create or replace package saas_admin_ops authid definer as
  /* Non-activating platform operations. No charging, deletion or plan activation. */
  procedure create_price_draft(p_plan_id in number, p_period in varchar2,
                              p_amount_text in varchar2, p_effective_iso in varchar2);
  procedure cancel_pending_deletion(p_deletion_id in number, p_reason in varchar2);
  procedure update_plan_copy(p_plan_id in number, p_expected_version in number,
                             p_name in varchar2, p_tagline in varchar2);
  procedure acknowledge_security(p_event_id in number);
  procedure review_abuse(p_abuse_id in number);
  procedure update_reference_label(p_kind in varchar2, p_code in varchar2, p_expected_version in number, p_label in varchar2);
  procedure investigate_error(p_error_id in number);
  procedure place_legal_hold(p_tenant_id in number, p_reason in varchar2);
  procedure revoke_customer_sessions(p_user_id in number, p_reason in varchar2);
  procedure create_email_template_draft(p_template_id in number, p_subject in varchar2, p_heading in varchar2);
  procedure update_feature_note(p_plan_feature_id in number, p_expected_version in number, p_note in varchar2);
  procedure update_policy_description(p_step_id in number, p_expected_version in number, p_description in varchar2);
end saas_admin_ops;
/
create or replace package body saas_admin_ops as
  procedure require_admin is
  begin
    saas_authz.assert_platform('SUPER_ADMIN');
    if nvl(saas_ctx.platform_role, 'NONE') <> 'SUPER_ADMIN' then
      raise_application_error(-20001, 'Platform administrator required.');
    end if;
  end require_admin;

  procedure create_price_draft(p_plan_id in number, p_period in varchar2,
                              p_amount_text in varchar2, p_effective_iso in varchar2) is
    l_plan number; l_version number; l_amount number; l_effective date;
  begin
    require_admin;
    if p_period is null or p_period not in ('MONTHLY','YEARLY') then
      raise_application_error(-20001, 'Choose a monthly or yearly billing period.');
    end if;
    if p_amount_text is null or not regexp_like(p_amount_text, '^[0-9]{1,10}(\.[0-9]{1,2})?$') then
      raise_application_error(-20001, 'Enter a USD amount with up to two decimal places.');
    end if;
    l_amount := to_number(p_amount_text, '9999999990D99', 'NLS_NUMERIC_CHARACTERS=''.,''');
    if l_amount <= 0 then raise_application_error(-20001, 'Amount must be positive.'); end if;
    if p_effective_iso is null or not regexp_like(p_effective_iso, '^[0-9]{4}-[0-9]{2}-[0-9]{2}$') then
      raise_application_error(-20001, 'Enter an effective date in YYYY-MM-DD format.');
    end if;
    l_effective := to_date(p_effective_iso, 'FXYYYY-MM-DD');
    if l_effective < trunc(cast(saas_util.utc_now as date)) then
      raise_application_error(-20001, 'Effective date cannot be in the past.');
    end if;
    -- Lock the plan before allocating the next price version.
    select plan_id into l_plan from saas_plans
     where plan_id = p_plan_id and plan_type = 'PAID' and status = 'ACTIVE' for update;
    select nvl(max(version_no),0)+1 into l_version from saas_plan_prices
     where plan_id = l_plan and billing_period = p_period and currency_code = 'USD';
    insert into saas_plan_prices
      (plan_id,version_no,billing_period,currency_code,amount,is_custom,effective_from,status)
    values(l_plan,l_version,p_period,'USD',l_amount,'N',l_effective,'DRAFT');
    -- Existing security/audit trigger records the change. The subscription price
    -- resolver reads ACTIVE rows only; this action does not change customer pricing.
  end create_price_draft;

  procedure cancel_pending_deletion(p_deletion_id in number, p_reason in varchar2) is
    l_status saas_deletion_queue.status%type;
  begin
    require_admin;
    if trim(p_reason) is null or length(p_reason)>400 then
      raise_application_error(-20001, 'Enter a cancellation reason of up to 400 characters.');
    end if;
    select status into l_status from saas_deletion_queue
      where deletion_id=p_deletion_id for update;
    if l_status not in ('PENDING_REVIEW','DRY_RUN_DONE','APPROVED','BLOCKED') then
      raise_application_error(-20001, 'This queue entry can no longer be cancelled.');
    end if;
    saas_lifecycle.cancel_deletion(p_deletion_id,trim(p_reason));
    saas_audit.security_event('DELETION_CANCELLED','MEDIUM',
                              'Platform administrator cancelled deletion queue entry ' || p_deletion_id);
  end cancel_pending_deletion;
  procedure update_plan_copy(p_plan_id in number, p_expected_version in number,
                             p_name in varchar2, p_tagline in varchar2) is
  begin
    require_admin;
    if trim(p_name) is null or length(trim(p_name)) > 100 or length(trim(p_tagline)) > 300
       or p_expected_version is null then
      raise_application_error(-20001, 'Enter a valid plan name, tagline and record version.');
    end if;
    update saas_plans set plan_name=trim(p_name), tagline=trim(p_tagline)
     where plan_id=p_plan_id and row_version=p_expected_version;
    if sql%rowcount <> 1 then
      raise_application_error(-20001, 'Plan changed or no longer exists. Refresh the report and try again.');
    end if;
    -- The existing plan trigger records the change. No price, entitlement or status changes.
  end update_plan_copy;

  procedure acknowledge_security(p_event_id in number) is
    l_chg json_object_t := json_object_t();
  begin
    require_admin;
    update saas_security_events set status='ACKNOWLEDGED'
     where event_id=p_event_id and status='OPEN';
    if sql%rowcount <> 1 then
      raise_application_error(-20001, 'Only an open security event can be acknowledged.');
    end if;
    saas_audit.add(l_chg,'STATUS','OPEN','ACKNOWLEDGED','U');
    saas_audit.write_change('SAAS_SECURITY_EVENTS',to_char(p_event_id),'U',null,null,null,l_chg);
  end acknowledge_security;

  procedure review_abuse(p_abuse_id in number) is
    l_chg json_object_t := json_object_t();
  begin
    require_admin;
    update saas_abuse_events set status='REVIEWED'
     where abuse_id=p_abuse_id and status='NEW';
    if sql%rowcount <> 1 then
      raise_application_error(-20001, 'Only a new abuse event can be marked reviewed.');
    end if;
    saas_audit.add(l_chg,'STATUS','NEW','REVIEWED','U');
    saas_audit.write_change('SAAS_ABUSE_EVENTS',to_char(p_abuse_id),'U',null,null,null,l_chg);
  end review_abuse;

  procedure update_reference_label(p_kind in varchar2, p_code in varchar2, p_expected_version in number, p_label in varchar2) is
  begin
    require_admin;
    if trim(p_label) is null or length(trim(p_label)) > 200 or p_expected_version is null then
      raise_application_error(-20001, 'Enter a display name and the current record version.');
    end if;
    if p_kind = 'COUNTRY' then
      update cfg_countries set country_name=trim(p_label)
       where country_code=p_code and row_version=p_expected_version;
    elsif p_kind = 'CURRENCY' then
      update cfg_currencies set currency_name=trim(p_label)
       where currency_code=p_code and row_version=p_expected_version;
    else
      raise_application_error(-20001, 'Unsupported catalog type.');
    end if;
    if sql%rowcount<>1 then
      raise_application_error(-20001, 'Catalog record changed or does not exist. Refresh the report.');
    end if;
    -- Existing catalog triggers audit the change; ISO codes, currency precision,
    -- geography, locale behavior, and existing records remain unchanged.
  end update_reference_label;

  procedure investigate_error(p_error_id in number) is
    l_change json_object_t := json_object_t();
  begin
    require_admin;
    update saas_error_log set status='INVESTIGATING'
     where error_id=p_error_id and status='OPEN';
    if sql%rowcount<>1 then
      raise_application_error(-20001, 'Only an open error can be marked investigating.');
    end if;
    saas_audit.add(l_change,'STATUS','OPEN','INVESTIGATING','U');
    saas_audit.write_change('SAAS_ERROR_LOG',to_char(p_error_id),'U',null,null,null,l_change);
  end investigate_error;

  procedure place_legal_hold(p_tenant_id in number, p_reason in varchar2) is
    l_system boolean := false;
    l_change json_object_t := json_object_t();
  begin
    require_admin;
    if trim(p_reason) is null or length(trim(p_reason))>400 then
      raise_application_error(-20001,'A legal hold reason of up to 400 characters is required.');
    end if;
    saas_ctx.begin_system; l_system:=true;
    update saas_tenants set legal_hold='Y',legal_hold_reason=trim(p_reason)
     where tenant_id=p_tenant_id and status<>'DELETED' and legal_hold='N';
    if sql%rowcount<>1 then
      raise_application_error(-20001,'Tenant does not exist, is deleted, or is already on hold.');
    end if;
    saas_ctx.end_system; l_system:=false;
    saas_audit.add(l_change,'LEGAL_HOLD','N','Y','U');
    saas_audit.write_change('SAAS_TENANTS',to_char(p_tenant_id),'U',p_tenant_id,null,null,l_change);
  exception when others then
    if l_system then saas_ctx.end_system; end if;
    raise;
  end place_legal_hold;

  procedure revoke_customer_sessions(p_user_id in number, p_reason in varchar2) is
    l_user number; l_count number; l_system boolean := false;
    l_change json_object_t := json_object_t();
  begin
    require_admin;
    if p_user_id is null or p_user_id=saas_ctx.user_id or trim(p_reason) is null
       or length(trim(p_reason))>180 then
      raise_application_error(-20001,'Select another customer and enter a reason of up to 180 characters.');
    end if;
    select user_id into l_user from saas_users where user_id=p_user_id and status='ACTIVE' for update;
    select count(*) into l_count from saas_platform_admins where user_id=l_user and status='ACTIVE';
    if l_count<>0 then raise_application_error(-20001,'Platform administrator sessions are not managed here.'); end if;
    saas_ctx.begin_system; l_system:=true;
    update saas_user_sessions set status='REVOKED',revoked_at=saas_util.utc_now,
      revoke_reason=substr('Platform: '||trim(p_reason),1,200)
     where user_id=l_user and status='ACTIVE';
    l_count:=sql%rowcount;
    if l_count=0 then raise_application_error(-20001,'No active sessions to revoke.'); end if;
    saas_ctx.end_system; l_system:=false;
    saas_audit.add(l_change,'REVOKED_SESSION_COUNT',0,l_count,'U');
    saas_audit.write_change('SAAS_USER_SESSIONS',to_char(l_user),'U',null,null,null,l_change);
    -- No change to passwords, account status, tenant membership or subscriptions.
  exception when others then
    if l_system then saas_ctx.end_system; end if;
    raise;
  end revoke_customer_sessions;

  procedure create_email_template_draft(p_template_id in number, p_subject in varchar2, p_heading in varchar2) is
    l_source saas_email_templates%rowtype;
    l_latest number;
    l_version number;
  begin
    require_admin;
    if trim(p_subject) is null or length(trim(p_subject))>300 or length(trim(p_heading))>300
       or instr(p_subject,chr(10))>0 or instr(p_subject,chr(13))>0
       or instr(p_heading,chr(10))>0 or instr(p_heading,chr(13))>0 then
      raise_application_error(-20001,'Enter a valid single-line subject and heading.');
    end if;
    select * into l_source from saas_email_templates
     where template_id=p_template_id and status='ACTIVE' for update;
    select max(version_no) into l_latest from saas_email_templates
      where template_code=l_source.template_code and language_code=l_source.language_code and status='ACTIVE';
    if l_latest<>l_source.version_no then
      raise_application_error(-20001,'Choose the latest active source template.');
    end if;
    select nvl(max(version_no),0)+1 into l_version from saas_email_templates
      where template_code=l_source.template_code and language_code=l_source.language_code;
    insert into saas_email_templates(template_code,language_code,version_no,template_name,category,subject,
       heading,body_html,body_text,cta_label,is_sensitive,status)
    values(l_source.template_code,l_source.language_code,l_version,l_source.template_name,l_source.category,
       trim(p_subject),trim(p_heading),l_source.body_html,l_source.body_text,l_source.cta_label,l_source.is_sensitive,'DRAFT');
    -- The active template resolver excludes DRAFT. No email is queued or sent.
  end create_email_template_draft;

  procedure update_feature_note(p_plan_feature_id in number, p_expected_version in number, p_note in varchar2) is
  begin
    require_admin;
    if p_expected_version is null or length(trim(p_note))>200 then
      raise_application_error(-20001,'Enter the current record version and a note of up to 200 characters.');
    end if;
    update saas_plan_features set note=trim(p_note)
     where plan_feature_id=p_plan_feature_id and row_version=p_expected_version;
    if sql%rowcount<>1 then raise_application_error(-20001,'Feature record changed. Refresh the report.'); end if;
    -- No entitlement, module release status or inclusion flag changes.
  end update_feature_note;

  procedure update_policy_description(p_step_id in number, p_expected_version in number, p_description in varchar2) is
  begin
    require_admin;
    if p_expected_version is null or trim(p_description) is null or length(trim(p_description))>400 then
      raise_application_error(-20001,'Enter the current record version and a description of up to 400 characters.');
    end if;
    update saas_retention_policy set description=trim(p_description)
     where policy_step_id=p_step_id and row_version=p_expected_version;
    if sql%rowcount<>1 then raise_application_error(-20001,'Policy record changed. Refresh the report.'); end if;
    -- Preserve all approved policy dates, actions, templates and status.
  end update_policy_description;

end saas_admin_ops;
/
