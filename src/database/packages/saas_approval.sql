create or replace package saas_approval authid definer as
  /* Approval-workflow configuration rules. The runtime routing engine (submit / approve / reject)
     is provided for configuration testing; transactional documents arrive in later phases. */
  procedure assert_delegation_allowed(p_tenant_id in number, p_company_id in number, p_from_user in number,
                                      p_to_user in number, p_document_type in varchar2);
  function  submit(p_document_type in varchar2, p_document_ref in varchar2, p_amount in number default null,
                   p_currency in varchar2 default null, p_branch_id in number default null) return number;
  procedure act(p_request_id in number, p_action in varchar2, p_comments in varchar2 default null);
  function  can_approve(p_request_id in number, p_user_id in number default null) return varchar2;
end saas_approval;
/
create or replace package body saas_approval as

  procedure assert_delegation_allowed(p_tenant_id in number, p_company_id in number, p_from_user in number,
                                      p_to_user in number, p_document_type in varchar2) is
    l_cnt pls_integer;
  begin
    if p_from_user = p_to_user then saas_util.raise_error('APR-001'); end if;
    -- only the delegating user, or an administrator of approvals, may create the delegation
    if p_from_user <> saas_ctx.user_id and not saas_authz.can('WF.DELEGATION', 'MANAGE') then
      saas_util.raise_error('SEC-003');
    end if;
    select count(*) into l_cnt from saas_user_companies
     where tenant_id = p_tenant_id and company_id = p_company_id and user_id = p_to_user and status = 'ACTIVE';
    if l_cnt = 0 and saas_authz.tenant_wide_access is null then
      saas_util.raise_error('APR-002');
    end if;
    -- no delegation chains (A->B while B->C active for the same document type)
    select count(*) into l_cnt from cfg_delegations
     where tenant_id = p_tenant_id and company_id = p_company_id and from_user_id = p_to_user and status = 'ACTIVE'
       and (document_type = p_document_type or document_type is null or p_document_type is null)
       and nvl(end_date, date '9999-12-31') >= trunc(sysdate);
    if l_cnt > 0 then saas_util.raise_error('APR-003'); end if;
  end assert_delegation_allowed;

  function pick_workflow(p_document_type in varchar2, p_branch_id in number) return cfg_approval_workflows%rowtype is
    l_wf cfg_approval_workflows%rowtype;
  begin
    select * into l_wf from (
      select * from cfg_approval_workflows
       where tenant_id = saas_ctx.tenant_id and company_id = saas_ctx.company_id and status = 'ACTIVE'
         and document_type = p_document_type
         and (branch_id = p_branch_id or branch_id is null)
         and trunc(sysdate) between nvl(effective_from, date '1900-01-01') and nvl(effective_to, date '9999-12-31')
       order by case when branch_id is null then 1 else 0 end, workflow_id)
     where rownum = 1;
    return l_wf;
  exception when no_data_found then
    saas_util.raise_error('APR-004', p_document_type);
  end pick_workflow;

  function submit(p_document_type in varchar2, p_document_ref in varchar2, p_amount in number default null,
                  p_currency in varchar2 default null, p_branch_id in number default null) return number is
    l_wf cfg_approval_workflows%rowtype := pick_workflow(p_document_type, p_branch_id);
    l_id number;
  begin
    insert into saas_approval_requests (tenant_id, company_id, branch_id, workflow_id, document_type, document_ref,
                                        amount, currency_code, requested_by, current_level_no, status)
    values (saas_ctx.tenant_id, saas_ctx.company_id, p_branch_id, l_wf.workflow_id, p_document_type, p_document_ref,
            p_amount, p_currency, saas_ctx.user_id, 1, 'PENDING')
    returning request_id into l_id;
    return l_id;
  end submit;

  function can_approve(p_request_id in number, p_user_id in number default null) return varchar2 is
    l_user number := coalesce(p_user_id, saas_ctx.user_id);
    l_req  saas_approval_requests%rowtype;
    l_wf   cfg_approval_workflows%rowtype;
    l_cnt  pls_integer;
  begin
    select * into l_req from saas_approval_requests where request_id = p_request_id and tenant_id = saas_ctx.tenant_id;
    select * into l_wf from cfg_approval_workflows where workflow_id = l_req.workflow_id;
    if l_req.status <> 'PENDING' then return 'N'; end if;
    if l_req.requested_by = l_user and nvl(l_wf.allow_self_approval, 'N') = 'N' then return 'N'; end if;
    select count(*) into l_cnt
      from cfg_approver_assignments a
      join cfg_approval_levels l on l.level_id = a.level_id
     where a.workflow_id = l_wf.workflow_id and l.level_no = l_req.current_level_no and a.status = 'ACTIVE'
       and trunc(sysdate) between nvl(a.valid_from, date '1900-01-01') and nvl(a.valid_to, date '9999-12-31')
       and (l_req.branch_id is null or a.branch_id is null or a.branch_id = l_req.branch_id)
       and ( (a.approver_type = 'USER' and (a.user_id = l_user
               or exists (select 1 from cfg_delegations d
                           where d.tenant_id = l_req.tenant_id and d.company_id = l_req.company_id and d.status = 'ACTIVE'
                             and d.from_user_id = a.user_id and d.to_user_id = l_user
                             and (d.document_type is null or d.document_type = l_req.document_type)
                             and trunc(sysdate) between d.start_date and nvl(d.end_date, date '9999-12-31'))))
          or (a.approver_type = 'ROLE' and exists (select 1 from saas_user_roles ur
                           where ur.tenant_id = l_req.tenant_id and ur.user_id = l_user and ur.role_id = a.role_id
                             and ur.status = 'ACTIVE'
                             and trunc(sysdate) between nvl(ur.valid_from, date '1900-01-01') and nvl(ur.valid_to, date '9999-12-31'))) );
    return case when l_cnt > 0 then 'Y' else 'N' end;
  exception when no_data_found then
    return 'N';
  end can_approve;

  procedure act(p_request_id in number, p_action in varchar2, p_comments in varchar2 default null) is
    l_req saas_approval_requests%rowtype;
    l_max number;
  begin
    if p_action not in ('APPROVE', 'REJECT', 'RETURN') then saas_util.raise_error('VAL-003'); end if;
    select * into l_req from saas_approval_requests where request_id = p_request_id and tenant_id = saas_ctx.tenant_id for update;
    if can_approve(p_request_id) <> 'Y' then
      saas_audit.security_event('APPROVAL_DENIED', 'MEDIUM', 'Approval action refused for request ' || p_request_id, saas_ctx.tenant_id);
      saas_util.raise_error('SEC-003');
    end if;
    insert into saas_approval_actions (tenant_id, company_id, request_id, level_no, approver_user_id, action_code, comments, acted_at)
    values (l_req.tenant_id, l_req.company_id, p_request_id, l_req.current_level_no, saas_ctx.user_id, p_action, p_comments, saas_util.utc_now);
    select max(level_no) into l_max from cfg_approval_levels where workflow_id = l_req.workflow_id and status = 'ACTIVE';
    update saas_approval_requests
       set status = case when p_action = 'REJECT' then 'REJECTED'
                         when p_action = 'RETURN' then 'RETURNED'
                         when current_level_no >= nvl(l_max, 1) then 'APPROVED'
                         else status end,
           current_level_no = case when p_action = 'APPROVE' and current_level_no < nvl(l_max, 1) then current_level_no + 1 else current_level_no end,
           completed_at = case when p_action <> 'APPROVE' or current_level_no >= nvl(l_max, 1) then saas_util.utc_now end
     where request_id = p_request_id;
  end act;

end saas_approval;
/
