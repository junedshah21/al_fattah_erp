-- Al Fattah ERP — Inventory: additive extensions of the shared masters created with Purchase.
-- Plain DDL source. tools/afgen/inventory_install.py guards every statement:
--   alter table T add C ...        runs only when column C is missing (nullable or defaulted columns only)
--   alter table T add constraint K runs only when constraint K is missing
-- Nothing is dropped, renamed or narrowed. Existing rows keep their values; new columns get their defaults.

-- Items (AFD_ITEMS, created by Purchase). Batch tracking reuses the existing LOT_CONTROLLED flag.
alter table AFD_ITEMS add sku varchar2(60 char)
/
alter table AFD_ITEMS add stock_class varchar2(20 char) default on null 'TRADING' not null
/
alter table AFD_ITEMS add brand_id number
/
alter table AFD_ITEMS add product_group_id number
/
alter table AFD_ITEMS add sales_unit_id number
/
alter table AFD_ITEMS add serial_tracked varchar2(1 char) default on null 'N' not null
/
alter table AFD_ITEMS add expiry_tracked varchar2(1 char) default on null 'N' not null
/
alter table AFD_ITEMS add shelf_life_days number(6)
/
alter table AFD_ITEMS add storage_requirement varchar2(20 char) default on null 'AMBIENT' not null
/
alter table AFD_ITEMS add min_stock_qty number(20,6)
/
alter table AFD_ITEMS add max_stock_qty number(20,6)
/
alter table AFD_ITEMS add reorder_level number(20,6)
/
alter table AFD_ITEMS add reorder_qty number(20,6)
/
alter table AFD_ITEMS add safety_stock_qty number(20,6)
/
alter table AFD_ITEMS add lead_time_days number(5)
/
alter table AFD_ITEMS add default_warehouse_id number
/
alter table AFD_ITEMS add picking_rule varchar2(10 char) default on null 'FEFO' not null
/
alter table AFD_ITEMS add variant_of_item_id number
/
alter table AFD_ITEMS add variant_attributes varchar2(400 char)
/
alter table AFD_ITEMS add constraint afd_item_cls_ck check (stock_class in ('RAW_MATERIAL','FINISHED_GOOD','SEMI_FINISHED','TRADING','CONSUMABLE','SPARE_PART','NON_STOCK','SERVICE'))
/
alter table AFD_ITEMS add constraint afd_item_trk_ck check (serial_tracked in ('Y','N') and expiry_tracked in ('Y','N'))
/
alter table AFD_ITEMS add constraint afd_item_stor_ck check (storage_requirement in ('AMBIENT','CHILLED','FROZEN','HAZARDOUS','SECURE','BULK'))
/
alter table AFD_ITEMS add constraint afd_item_pick_ck check (picking_rule in ('FEFO','FIFO'))
/
alter table AFD_ITEMS add constraint afd_item_lvl_ck check (nvl(min_stock_qty,0) >= 0 and nvl(max_stock_qty,0) >= 0 and nvl(reorder_level,0) >= 0 and nvl(reorder_qty,0) >= 0 and nvl(safety_stock_qty,0) >= 0 and nvl(lead_time_days,0) >= 0 and nvl(shelf_life_days,0) >= 0 and (max_stock_qty is null or min_stock_qty is null or max_stock_qty >= min_stock_qty))
/
alter table AFD_ITEMS add constraint afd_item_su_fk foreign key (sales_unit_id) references AFD_CFG_UNITS (unit_id)
/
alter table AFD_ITEMS add constraint afd_item_dwh_fk foreign key (default_warehouse_id, company_id) references AFD_WAREHOUSES (warehouse_id, company_id)
/
alter table AFD_ITEMS add constraint afd_item_var_fk foreign key (variant_of_item_id, company_id) references AFD_ITEMS (item_id, company_id)
/
-- Warehouses (AFD_WAREHOUSES). Warehouse types keep the existing list.
alter table AFD_WAREHOUSES add operating_status varchar2(12 char) default on null 'OPERATIONAL' not null
/
alter table AFD_WAREHOUSES add capacity_qty number(20,4)
/
alter table AFD_WAREHOUSES add capacity_unit varchar2(30 char)
/
alter table AFD_WAREHOUSES add constraint afd_wh_ops_ck check (operating_status in ('OPERATIONAL','RESTRICTED','CLOSED'))
/
-- Storage locations (AFD_STORAGE_LOCATIONS): hierarchy zone > aisle > rack > shelf > bin, and a role.
alter table AFD_STORAGE_LOCATIONS add parent_location_id number
/
alter table AFD_STORAGE_LOCATIONS add location_kind varchar2(10 char) default on null 'BIN' not null
/
alter table AFD_STORAGE_LOCATIONS add location_role varchar2(12 char) default on null 'STORAGE' not null
/
alter table AFD_STORAGE_LOCATIONS add stock_allowed varchar2(1 char) default on null 'Y' not null
/
alter table AFD_STORAGE_LOCATIONS add capacity_qty number(20,4)
/
alter table AFD_STORAGE_LOCATIONS add allowed_storage varchar2(20 char)
/
alter table AFD_STORAGE_LOCATIONS add pick_sequence number(8)
/
alter table AFD_STORAGE_LOCATIONS add constraint afd_loc_kind_ck check (location_kind in ('ZONE','AISLE','RACK','SHELF','BIN','AREA'))
/
alter table AFD_STORAGE_LOCATIONS add constraint afd_loc_role_ck check (location_role in ('STORAGE','RECEIVING','DISPATCH','QUARANTINE','REJECTED','DAMAGED','TRANSIT','STAGING'))
/
alter table AFD_STORAGE_LOCATIONS add constraint afd_loc_yn_ck check (stock_allowed in ('Y','N'))
/
alter table AFD_STORAGE_LOCATIONS add constraint afd_loc_stor_ck check (allowed_storage is null or allowed_storage in ('AMBIENT','CHILLED','FROZEN','HAZARDOUS','SECURE','BULK'))
/
alter table AFD_STORAGE_LOCATIONS add constraint afd_loc_par_fk foreign key (parent_location_id, company_id) references AFD_STORAGE_LOCATIONS (location_id, company_id)
/
create index afd_loc_par_ix on AFD_STORAGE_LOCATIONS (parent_location_id)
/
