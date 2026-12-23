-- LOCAL QA FIXTURE ONLY (never part of the installation package).
-- Extends the Purchase isolation fixture (purchase_isolation_fixture.sql: companies AFPQAN / AFPQAS, users
-- QA_NORTH / QA_SOUTH) for the browser Inventory isolation test (t_inventory_isolation.js):
--   * Inventory ADMIN + RECEIVER grants for each user in its own company only
--   * one stock item, one bin and posted opening stock per company (through the Inventory APIs)
--   * one stock adjustment per company submitted by its own user (self-approval stays off)
-- Re-running changes nothing.
set serveroutput on
declare
  procedure company(p_code varchar2, p_user varchar2, p_item varchar2) is
    co number; wh number; loc number; it number; d number; ln number; n number; u_ea number;
  begin
    select max(company_id) into co from AFD_SAAS_COMPANIES where company_code = p_code;
    if co is null then raise_application_error(-20000, 'Run purchase_isolation_fixture.sql first.'); end if;
    select count(*) into n from AFD_INV_DOCS where company_id = co and reference_no = 'QA-INV-OPENING';
    if n > 0 then return; end if;
    AFD_CORE.set_test_user('AFERP_DEV_OWNER');
    AFD_INV.ensure_settings(co);
    update AFD_INV_SETTINGS set appr_opening = 'N' where company_id = co;
    select count(*) into n from AFD_INV_SETTINGS where company_id = co and self_approval = 'N';
    if n <> 1 then raise_application_error(-20000, 'Inventory self-approval must default to N.'); end if;
    insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability) values (p_user, co, 'INVENTORY', 'ADMIN');
    insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability) values (p_user, co, 'INVENTORY', 'RECEIVER');
    insert into AFD_SEC_USER_ACCESS (user_name, company_id, module_code, capability) values (p_user, co, 'INVENTORY', 'APPROVER');
    select warehouse_id into wh from AFD_WAREHOUSES where company_id = co and warehouse_code = 'WH-QA';
    insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind)
    values (co, wh, 'QA-B1', 'QA bin 1', 'BIN') returning location_id into loc;
    AFD_INV.prepare_warehouse(wh);
    select unit_id into u_ea from AFD_CFG_UNITS where unit_code = 'EA';
    insert into AFD_ITEMS (company_id, item_code, item_name, item_type, base_unit_id)
    values (co, p_item, p_code || ' stock item (synthetic)', 'STOCK', u_ea) returning item_id into it;
    insert into AFD_INV_ITEM_BARCODES (company_id, item_id, barcode) values (co, it, 'QA-BC-' || p_code);
    AFD_CORE.set_test_user(p_user);
    d := AFD_INV_DOC.create_doc(co, 'OPENING_STOCK', wh, p_reference => 'QA-INV-OPENING');
    ln := AFD_INV_DOC.add_line(d, it, 25, u_ea, p_to_location_id => loc, p_unit_cost => 10);
    AFD_INV_DOC.submit(d);
    AFD_INV_DOC.post(d);
    d := AFD_INV_DOC.create_doc(co, 'STOCK_ADJUSTMENT', wh, p_reason_code => 'FOUND', p_reference => 'QA-INV-ADJ-' || p_code);
    ln := AFD_INV_DOC.add_line(d, it, 1, u_ea, p_to_location_id => loc, p_unit_cost => 10);
    AFD_INV_DOC.submit(d);
    AFD_CORE.set_test_user(null);
  end;
begin
  company('AFPQAN', 'QA_NORTH', 'QAN-STK');
  company('AFPQAS', 'QA_SOUTH', 'QAS-STK');
  commit;
  for r in (select c.company_code, (select count(*) from AFD_INV_DOCS d where d.company_id = c.company_id) docs,
                   (select listagg(doc_status, ',') within group (order by doc_id) from AFD_INV_DOCS d where d.company_id = c.company_id) st
              from AFD_SAAS_COMPANIES c where c.company_code in ('AFPQAN', 'AFPQAS') order by 1) loop
    dbms_output.put_line('FIXTURE ' || r.company_code || ' inventory documents=' || r.docs || ' (' || r.st || ')');
  end loop;
exception when others then
  AFD_CORE.set_test_user(null);
  rollback;
  raise;
end;
/
