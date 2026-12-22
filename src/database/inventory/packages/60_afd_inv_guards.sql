-- Inventory guard triggers. These make the database itself refuse any stock change that does not come from the
-- posting engine, whatever the client (page, REST, SQL Workshop, another package):
--   * stock tables (ledger, balances, positions, cost layers, serials, reservations, batches, counts, ...) accept
--     writes only while AFD_INV_STOCK is active (AFD_INV.engine_active);
--   * the stock ledger is append-only: no update or delete, ever;
--   * documents and lines can be created and changed by forms only while DRAFT or REJECTED, never their status,
--     number, values or posting fields, and only by users with the capability the document type needs;
--   * item tracking settings, base unit and type, location stock rules and the costing method cannot change once
--     stock has moved.

create or replace trigger AFD_INV_STOCK_TABLES_G1
before insert or update or delete on AFD_INV_ITEM_WH
begin
  if not AFD_INV.engine_active then
    raise_application_error(-20100, 'Stock positions are changed only by posting inventory documents.');
  end if;
end;
/
create or replace trigger AFD_INV_STOCK_TABLES_G2
before insert or update or delete on AFD_INV_BALANCES
begin
  if not AFD_INV.engine_active then
    raise_application_error(-20100, 'Stock balances are changed only by posting inventory documents.');
  end if;
end;
/
create or replace trigger AFD_INV_LEDGER_G
before insert or update or delete on AFD_INV_LEDGER
begin
  if updating or deleting then
    raise_application_error(-20100, 'The stock ledger is append-only. Post a reversal document instead.');
  end if;
  if not AFD_INV.engine_active then
    raise_application_error(-20100, 'Stock movements are recorded only by posting inventory documents.');
  end if;
end;
/
create or replace trigger AFD_INV_STOCK_TABLES_G3
before insert or update or delete on AFD_INV_COST_LAYERS
begin
  if not AFD_INV.engine_active then
    raise_application_error(-20100, 'Cost layers are changed only by posting inventory documents.');
  end if;
end;
/
create or replace trigger AFD_INV_STOCK_TABLES_G4
before insert or update or delete on AFD_INV_LAYER_USES
begin
  if not AFD_INV.engine_active or updating or deleting then
    raise_application_error(-20100, 'Cost layer usage is recorded only by posting inventory documents.');
  end if;
end;
/
create or replace trigger AFD_INV_STOCK_TABLES_G5
before insert or update or delete on AFD_INV_SERIALS
begin
  if not AFD_INV.engine_active then
    raise_application_error(-20100, 'Serial numbers are registered and moved only by inventory documents.');
  end if;
end;
/
create or replace trigger AFD_INV_STOCK_TABLES_G6
before insert or update or delete on AFD_INV_SERIAL_MOVES
begin
  if not AFD_INV.engine_active or updating or deleting then
    raise_application_error(-20100, 'Serial history is recorded only by inventory documents.');
  end if;
end;
/
create or replace trigger AFD_INV_STOCK_TABLES_G7
before insert or update or delete on AFD_INV_RESERVATIONS
begin
  if not AFD_INV.engine_active then
    raise_application_error(-20100, 'Reservations are changed only through the reservation functions.');
  end if;
end;
/
create or replace trigger AFD_INV_STOCK_TABLES_G8
before insert or update or delete on AFD_INV_ALLOCATIONS
begin
  if not AFD_INV.engine_active then
    raise_application_error(-20100, 'Allocations are changed only through the reservation functions.');
  end if;
end;
/
create or replace trigger AFD_INV_STOCK_TABLES_G9
before insert or update or delete on AFD_INV_BATCHES
begin
  if not AFD_INV.engine_active then
    raise_application_error(-20100, 'Batches are created by receipts and changed through the batch functions.');
  end if;
end;
/
create or replace trigger AFD_INV_STOCK_TABLES_G10
before insert or update or delete on AFD_INV_COUNTS
begin
  if not AFD_INV.engine_active then
    raise_application_error(-20100, 'Counts are changed only through the counting functions.');
  end if;
end;
/
create or replace trigger AFD_INV_STOCK_TABLES_G11
before insert or update or delete on AFD_INV_COUNT_LINES
begin
  if not AFD_INV.engine_active then
    raise_application_error(-20100, 'Count sheets are changed only through the counting functions.');
  end if;
end;
/
create or replace trigger AFD_INV_STOCK_TABLES_G12
before insert or update or delete on AFD_INV_REPLENISHMENT
begin
  if not AFD_INV.engine_active then
    raise_application_error(-20100, 'Replenishment recommendations are changed only through the replenishment functions.');
  end if;
end;
/
create or replace trigger AFD_INV_STOCK_TABLES_G13
before insert or update or delete on AFD_INV_EVENT_LOG
begin
  if not AFD_INV.engine_active then
    raise_application_error(-20100, 'The integration log is written only by the integration.');
  end if;
end;
/
create or replace trigger AFD_INV_STOCK_TABLES_G14
before insert or update or delete on AFD_INV_SOURCE_LINKS
begin
  if not AFD_INV.engine_active then
    raise_application_error(-20100, 'Source links are written only by the integration.');
  end if;
end;
/
-- Documents: numbering, and the form rules.
create or replace trigger AFD_INV_DOCS_G
before insert or update or delete on AFD_INV_DOCS
for each row
declare
  l_cap varchar2(30);
begin
  if inserting then
    if :new.branch_id is null and :new.warehouse_id is not null then
      select max(branch_id) into :new.branch_id from AFD_WAREHOUSES where warehouse_id = :new.warehouse_id;
    end if;
    if :new.doc_no is null then
      :new.doc_no := AFD_CORE.next_doc_no(:new.company_id, :new.doc_type, nvl(:new.doc_date, trunc(sysdate)), :new.branch_id);
    end if;
  end if;
  if AFD_INV.engine_active then return; end if;
  if deleting then
    raise_application_error(-20100, 'Inventory documents are cancelled, not deleted.');
  end if;
  if inserting then
    if :new.doc_status <> 'DRAFT' or :new.posted_at is not null or :new.posted_by is not null or :new.reversal_of_doc_id is not null
       or :new.approval_required <> 'N' or :new.total_value <> 0 or nvl(:new.source_module, 'INVENTORY') <> 'INVENTORY'
       or :new.doc_type in ('STOCK_REVERSAL','INV_GOODS_RECEIPT','COUNT_ADJUSTMENT','QUALITY_RELEASE') and not AFD_CORE.is_installer then
      raise_application_error(-20100, 'This kind of inventory document is created by the system, and new documents start as drafts.');
    end if;
  else
    if :old.doc_status not in ('DRAFT','REJECTED') then
      raise_application_error(-20100, 'Only draft or rejected documents can be changed.');
    end if;
    if AFD_CORE.differs(:new.doc_status, :old.doc_status) or AFD_CORE.differs(:new.doc_no, :old.doc_no)
       or AFD_CORE.differs(:new.doc_type, :old.doc_type) or AFD_CORE.differs(:new.total_value, :old.total_value)
       or AFD_CORE.differs(:new.approval_required, :old.approval_required) or AFD_CORE.differs(:new.reversal_of_doc_id, :old.reversal_of_doc_id)
       or AFD_CORE.differs(:new.source_module, :old.source_module) or AFD_CORE.differs(:new.source_doc_id, :old.source_doc_id)
       or AFD_CORE.differs(:new.posted_by, :old.posted_by) or (:new.posted_at is not null and :old.posted_at is null) then
      raise_application_error(-20100, 'Status, number, values and posting details are set by the inventory workflow.');
    end if;
    if :old.source_module = 'PURCHASE' and AFD_CORE.differs(:new.warehouse_id, :old.warehouse_id) and :old.warehouse_id is not null then
      raise_application_error(-20100, 'The warehouse of a document created from Purchase is set by the Purchase receipt.');
    end if;
  end if;
  if not AFD_CORE.is_installer then
    l_cap := AFD_INV_DOC.capability_for(:new.doc_type);
    if :new.doc_type in ('MATERIAL_ISSUE','MATERIAL_RETURN') then
      AFD_INV.assert_any(:new.company_id, 'RECEIVER,REQUESTER');
    else
      AFD_INV.assert_cap(:new.company_id, l_cap);
    end if;
    AFD_INV.assert_wh(:new.warehouse_id, 'VIEW');
    if :new.to_warehouse_id is not null then AFD_INV.assert_wh(:new.to_warehouse_id, 'VIEW'); end if;
  end if;
end;
/
create or replace trigger AFD_INV_DOC_LINES_G
before insert or update or delete on AFD_INV_DOC_LINES
for each row
declare
  l_doc number := case when deleting then :old.doc_id else :new.doc_id end;
  l_co number;
begin
  if AFD_INV.engine_active then return; end if;
  select company_id into l_co from AFD_INV_DOCS where doc_id = l_doc;
  if not deleting and l_co <> :new.company_id then
    raise_application_error(-20100, 'The line must belong to the document''s company.');
  end if;
  AFD_INV_DOC.assert_edit(l_doc);
  if updating and AFD_CORE.differs(:new.doc_id, :old.doc_id) then
    raise_application_error(-20100, 'Lines cannot be moved to another document.');
  end if;
  if not deleting then
    -- Values computed by posting are never taken from a form.
    :new.qty_base := null;
    :new.received_qty := 0;
    :new.basis_qty := null;
    if inserting then :new.source_line_id := null; end if;
    if updating then :new.source_line_id := :old.source_line_id; end if;
  end if;
end;
/
-- Settings: costing method and base currency are fixed once stock has moved.
create or replace trigger AFD_INV_SETTINGS_G
before update on AFD_INV_SETTINGS
for each row
declare
  n number;
begin
  if AFD_CORE.differs(:new.costing_method, :old.costing_method) or AFD_CORE.differs(:new.base_currency, :old.base_currency) then
    select count(*) into n from AFD_INV_LEDGER where company_id = :old.company_id and rownum = 1;
    if n > 0 then
      raise_application_error(-20100, 'The costing method and valuation currency cannot change after stock has been posted.');
    end if;
  end if;
  if :new.integration_start_at < :old.integration_start_at then
    raise_application_error(-20100, 'The integration start can only move forward; bring earlier receipts in with reconciliation.');
  end if;
end;
/
-- Item master rules once an item has stock movements.
create or replace trigger AFD_INV_ITEMS_G
before update of lot_controlled, serial_tracked, base_unit_id, item_type, company_id on AFD_ITEMS
for each row
declare
  n number;
begin
  if AFD_CORE.differs(:new.lot_controlled, :old.lot_controlled) or AFD_CORE.differs(:new.serial_tracked, :old.serial_tracked)
     or AFD_CORE.differs(:new.base_unit_id, :old.base_unit_id) or AFD_CORE.differs(:new.item_type, :old.item_type) then
    select count(*) into n from AFD_INV_LEDGER where item_id = :old.item_id and rownum = 1;
    if n > 0 then
      raise_application_error(-20100, 'Batch and serial tracking, base unit and item type cannot change after the item has stock movements.');
    end if;
  end if;
end;
/
create or replace trigger AFD_INV_LOCATIONS_G
before update of warehouse_id, stock_allowed, status on AFD_STORAGE_LOCATIONS
for each row
declare
  n number;
begin
  if AFD_CORE.differs(:new.warehouse_id, :old.warehouse_id)
     or (:new.stock_allowed = 'N' and :old.stock_allowed = 'Y') or (:new.status <> 'ACTIVE' and :old.status = 'ACTIVE') then
    select count(*) into n from AFD_INV_BALANCES where location_id = :old.location_id and qty_on_hand <> 0 and rownum = 1;
    if n > 0 then
      raise_application_error(-20100, 'Location ' || :old.location_code || ' holds stock. Move the stock out first.');
    end if;
  end if;
end;
/
create or replace trigger AFD_INV_WAREHOUSES_G
before update of status, operating_status on AFD_WAREHOUSES
for each row
declare
  n number;
begin
  if (:new.status <> 'ACTIVE' and :old.status = 'ACTIVE') or (:new.operating_status = 'CLOSED' and :old.operating_status <> 'CLOSED') then
    select count(*) into n from AFD_INV_ITEM_WH where warehouse_id = :old.warehouse_id
       and (available_qty <> 0 or quarantine_qty <> 0 or rejected_qty <> 0 or damaged_qty <> 0 or blocked_qty <> 0 or expired_qty <> 0
            or in_transit_qty <> 0) and rownum = 1;
    if n > 0 then
      raise_application_error(-20100, 'Warehouse ' || :old.warehouse_code || ' holds stock and cannot be closed or deactivated.');
    end if;
  end if;
end;
/
