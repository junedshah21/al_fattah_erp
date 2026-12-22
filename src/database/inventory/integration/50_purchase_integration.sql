-- Purchase to Inventory integration switch-on (step I50). Additive: one trigger on the Purchase outbox table and
-- the Inventory settings of existing companies. It never changes Purchase documents or posts historical receipts:
-- events created before this script ran are HISTORICAL and are brought into stock only by the explicit,
-- audited reconciliation on the Inventory integration page.
create or replace trigger AFD_INV_PURCHASE_EVENTS
for insert on AFD_INTEGRATION_EVENTS
compound trigger
  type t_ids is table of number index by pls_integer;
  g_ids t_ids;
  after each row is
  begin
    if :new.target_module = 'INVENTORY' and :new.source_module = 'PURCHASE' then
      g_ids(g_ids.count + 1) := :new.event_id;
    end if;
  end after each row;
  after statement is
  begin
    for i in 1 .. g_ids.count loop
      AFD_INV_PUR.on_event(g_ids(i));
    end loop;
    g_ids.delete;
  end after statement;
end AFD_INV_PURCHASE_EVENTS;
/
-- Inventory settings for existing companies (defaults; integration starts now for receipts posted from here on).
begin
  for c in (select company_id, base_currency from AFD_SAAS_COMPANIES
             where base_currency is not null
               and company_id not in (select company_id from AFD_INV_SETTINGS)) loop
    insert into AFD_INV_SETTINGS (company_id, base_currency) values (c.company_id, c.base_currency);
    dbms_output.put_line('Inventory settings created for company ' || c.company_id);
  end loop;
  merge into AFD_SCHEMA_COMPONENTS t using (select 'INVENTORY_PURCHASE_LINK' c, 'INVENTORY-DEV-1.0' v from dual) s
     on (t.component_code = s.c and t.version_label = s.v)
   when not matched then insert (component_code, version_label, notes)
        values (s.c, s.v, 'Purchase goods receipts, inspections, returns, reversals and landed costs post to Inventory from this point on.');
  commit;
end;
/
