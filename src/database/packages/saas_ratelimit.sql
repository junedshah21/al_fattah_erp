create or replace package saas_ratelimit authid definer as
  /* Fixed-window rate limiting keyed by an HMAC of the subject (IP or email), so raw
     identifiers are never stored.  Counters persist even if the caller rolls back. */
  function hit(p_scope in varchar2, p_subject in varchar2, p_limit in pls_integer, p_window_seconds in pls_integer) return boolean;
  function count_in_window(p_scope in varchar2, p_subject in varchar2, p_window_seconds in pls_integer) return pls_integer;
  procedure reset(p_scope in varchar2, p_subject in varchar2);
  procedure purge(p_older_than_hours in pls_integer default 48);
end saas_ratelimit;
/
create or replace package body saas_ratelimit as

  function window_start(p_window_seconds in pls_integer) return timestamp is
    l_now   timestamp := sys_extract_utc(systimestamp);
    l_epoch number := (cast(l_now as date) - date '1970-01-01') * 86400;
  begin
    return timestamp '1970-01-01 00:00:00' + numtodsinterval(floor(l_epoch / p_window_seconds) * p_window_seconds, 'SECOND');
  end window_start;

  function hit(p_scope in varchar2, p_subject in varchar2, p_limit in pls_integer, p_window_seconds in pls_integer) return boolean is
    pragma autonomous_transaction;
    l_key   raw(32);
    l_start timestamp := window_start(p_window_seconds);
    l_count pls_integer;
  begin
    if p_subject is null then commit; return true; end if;
    l_key := saas_crypto.hmac('RATE:' || p_scope, lower(p_subject));
    merge into saas_rate_limits r
    using (select p_scope scope_code, l_key bucket_key, l_start window_start from dual) s
       on (r.scope_code = s.scope_code and r.bucket_key = s.bucket_key and r.window_start = s.window_start)
     when matched then update set r.hit_count = r.hit_count + 1
     when not matched then insert (scope_code, bucket_key, window_start, hit_count)
          values (s.scope_code, s.bucket_key, s.window_start, 1);
    select hit_count into l_count from saas_rate_limits
     where scope_code = p_scope and bucket_key = l_key and window_start = l_start;
    commit;
    return l_count <= p_limit;
  exception
    when dup_val_on_index then   -- concurrent first hit in the same window: retry once as an update
      update saas_rate_limits set hit_count = hit_count + 1
       where scope_code = p_scope and bucket_key = l_key and window_start = l_start
       returning hit_count into l_count;
      commit;
      return l_count <= p_limit;
  end hit;

  function count_in_window(p_scope in varchar2, p_subject in varchar2, p_window_seconds in pls_integer) return pls_integer is
    l_count pls_integer;
    l_start timestamp := window_start(p_window_seconds);
    l_key   raw(32) := saas_crypto.hmac('RATE:' || p_scope, lower(p_subject));
  begin
    select nvl(max(hit_count), 0) into l_count from saas_rate_limits
     where scope_code = p_scope and bucket_key = l_key
       and window_start = l_start;
    return l_count;
  end count_in_window;

  procedure reset(p_scope in varchar2, p_subject in varchar2) is
    pragma autonomous_transaction;
  begin
    delete from saas_rate_limits
     where scope_code = p_scope and bucket_key = saas_crypto.hmac('RATE:' || p_scope, lower(p_subject));
    commit;
  end reset;

  procedure purge(p_older_than_hours in pls_integer default 48) is
  begin
    delete from saas_rate_limits where window_start < sys_extract_utc(systimestamp) - numtodsinterval(p_older_than_hours, 'HOUR');
  end purge;

end saas_ratelimit;
/
