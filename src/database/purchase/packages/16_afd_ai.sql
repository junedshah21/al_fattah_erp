-- Al Fattah ERP — AI assistant readiness (shared, all modules).
-- A secure tool interface that a future assistant could call. In this edition:
--   * no AI provider is connected and no outbound call is made (no network ACL, no credentials);
--   * only READ tools from the AFD_AI_TOOLS catalog can run, each with the capability it requires,
--     for one company the caller has access to; module data views add their own company filter;
--   * every call is logged in AFD_AI_CALL_LOG with metadata only (no inputs, no results).
-- Results are JSON objects {"ok":..,"outcome":..,"tool":..,"rows":[..]} so a refusal is returned, not raised.
create or replace package AFD_AI authid definer as
  c_max_rows constant pls_integer := 50;
  -- 'NOT_CONNECTED' in this edition. A connection would need an approved provider, a network ACL and
  -- stored credentials; none of these exist.
  function assistant_status return varchar2;
  function assistant_status_text return varchar2;
  -- Enabled tools the current user may call in at least one company (JSON array).
  function catalog_json(p_module in varchar2 default null) return clob;
  -- Runs one catalog tool for one company. p_args is a JSON object matching the tool's input schema.
  function invoke(p_tool_code in varchar2, p_company_id in number, p_args in clob default '{}',
                  p_channel in varchar2 default 'PREVIEW') return clob;
end AFD_AI;
/
create or replace package body AFD_AI as

  function assistant_status return varchar2 is
  begin
    return 'NOT_CONNECTED';
  end;

  function assistant_status_text return varchar2 is
  begin
    return 'No AI service is connected. Paid AI services are not activated in this edition; the tool catalog '
        || 'and call log are prepared so that an approved assistant can be connected later.';
  end;

  function catalog_json(p_module in varchar2 default null) return clob is
    l clob;
  begin
    select json_arrayagg(json_object('tool' value t.tool_code, 'module' value t.module_code, 'name' value t.tool_name,
                                     'description' value t.description, 'access' value t.access_mode,
                                     'capability' value t.required_capability, 'input_schema' value t.input_schema format json
                                     returning clob)
                         order by t.module_code, t.tool_code returning clob)
      into l
      from AFD_AI_TOOLS t
     where t.status = 'ENABLED' and t.access_mode = 'READ'
       and (p_module is null or t.module_code = upper(p_module))
       and exists (select 1 from AFD_SAAS_COMPANIES c
                    where c.status = 'ACTIVE' and AFD_CORE.has_access_y(c.company_id, t.required_capability, t.module_code) = 'Y');
    return nvl(l, to_clob('[]'));
  end;

  function result(p_ok in boolean, p_outcome in varchar2, p_tool in varchar2, p_message in varchar2) return clob is
    l clob; l_ok varchar2(5) := case when p_ok then 'true' else 'false' end;
  begin
    select json_object('ok' value l_ok format json, 'outcome' value p_outcome, 'tool' value p_tool, 'message' value p_message,
                       'rows' value '[]' format json returning clob)
      into l from dual;
    return l;
  end;

  function invoke(p_tool_code in varchar2, p_company_id in number, p_args in clob default '{}',
                  p_channel in varchar2 default 'PREVIEW') return clob is
    t       AFD_AI_TOOLS%rowtype;
    l_start timestamp with time zone := systimestamp;
    l_out   clob;
    l_rows  number;
    l_pkg   varchar2(30);
    l_args  clob := nvl(p_args, to_clob('{}'));
    l_chan  varchar2(20) := case when upper(p_channel) = 'ASSISTANT' then 'ASSISTANT' else 'PREVIEW' end;
    l_co    number;
    procedure log(p_outcome varchar2, p_message varchar2, p_rows number default null) is
    begin
      insert into AFD_AI_CALL_LOG (company_id, tool_code, channel, outcome, result_rows, duration_ms, message)
      values (l_co, substr(nvl(p_tool_code, '-'), 1, 60), l_chan, p_outcome, p_rows,
              round((extract(second from (systimestamp - l_start)) + 60 * extract(minute from (systimestamp - l_start))) * 1000),
              substr(p_message, 1, 400));
    end;
    function refuse(p_outcome varchar2, p_message varchar2) return clob is
    begin
      log(p_outcome, p_message);
      return result(false, p_outcome, p_tool_code, p_message);
    end;
  begin
    -- Only companies the caller can see are logged against; anything else is logged without a company.
    select max(company_id) into l_co from AFD_SAAS_COMPANIES
     where company_id = p_company_id
       and (AFD_CORE.has_access_y(company_id, 'VIEWER') = 'Y' or AFD_CORE.has_access_y(company_id, 'VIEWER', 'INVENTORY') = 'Y'
            or AFD_CORE.has_access_y(company_id, 'VIEWER', 'SALES') = 'Y');
    begin
      select * into t from AFD_AI_TOOLS where tool_code = upper(p_tool_code);
    exception when no_data_found then
      return refuse('UNKNOWN_TOOL', 'Unknown tool.');
    end;
    if t.status <> 'ENABLED' then return refuse('DISABLED', 'This tool is disabled.'); end if;
    if t.access_mode <> 'READ' then return refuse('NOT_ALLOWED', 'Only read-only tools can run in this edition.'); end if;
    if l_chan = 'ASSISTANT' and assistant_status <> 'CONNECTED' then
      return refuse('NOT_ALLOWED', 'No AI assistant is connected.');
    end if;
    if not AFD_CORE.has_access(p_company_id, t.required_capability, t.module_code) then
      return refuse('DENIED', 'You do not have ' || lower(t.required_capability) || ' access to this company.');
    end if;
    if dbms_lob.getlength(l_args) > 4000 or not json_exists(l_args, '$?(@.type() == "object")') then
      return refuse('INVALID_INPUT', 'The arguments must be a JSON object.');
    end if;
    -- Fixed module dispatch (no caller-supplied code or names reach dynamic SQL).
    l_pkg := case t.module_code when 'PURCHASE' then 'AFD_PUR_AI' when 'INVENTORY' then 'AFD_INV_AI'
                                        when 'SALES' then 'AFD_SAL_AI' end;
    if l_pkg is null then return refuse('NOT_ALLOWED', 'No tool provider for module ' || t.module_code || '.'); end if;
    begin
      execute immediate 'begin :r := ' || dbms_assert.simple_sql_name(l_pkg) || '.run(:t, :c, :a, :m); end;'
        using out l_out, in t.tool_code, in p_company_id, in l_args, in c_max_rows;
    exception
      when others then
        if sqlcode in (-20000, -20100) then
          return refuse(case sqlcode when -20100 then 'DENIED' else 'INVALID_INPUT' end,
                        regexp_replace(sqlerrm, '^ORA-[0-9]+: ', ''));
        end if;
        log('ERROR', 'Tool failed (' || sqlcode || ').');
        return result(false, 'ERROR', p_tool_code, 'The tool failed. The error was logged without its data.');
    end;
    l_rows := json_value(l_out, '$.size()' returning number);
    log('OK', null, l_rows);
    select json_object('ok' value 'true' format json, 'outcome' value 'OK', 'tool' value t.tool_code,
                       'company_id' value p_company_id, 'rows' value l_out format json returning clob)
      into l_out from dual;
    return l_out;
  end;
end AFD_AI;
/
