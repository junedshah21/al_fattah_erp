-- Al Fattah ERP — Sales pricing and tax engine.
--
-- Price resolution (resolve): active price lists in the document currency whose dates cover the document date;
-- order of preference: customer list, customer-group list, promotion list, the customer's assigned list, standard
-- list; then lower priority number; then a price line in the document unit before one in another unit (converted);
-- then the highest quantity break not above the quantity. The resolved values are copied to the document line.
--
-- Tax (calc): regime GST_IN splits the rate into CGST + SGST (half each, intra-state supply) or IGST (inter-state,
-- export or SEZ with payment of tax); exports and SEZ supplies under LUT/bond and regime NONE are zero-rated; VAT
-- applies one rate. Cess is a percentage of the taxable value. Every amount is rounded half away from zero to the
-- currency's minor units (AFD_CORE.round_amt) line by line; document totals are sums of rounded line amounts.
-- Tax-inclusive prices: taxable = round(net / (1 + (rate + cess) / 100)); tax is computed on that taxable value and
-- the taxable value is then set to net - tax, so the line total always equals the tax-inclusive net amount.
create or replace package AFD_SAL_PRICE authid definer as
  type t_price is record (
    price_list_id number, price_line_id number, unit_price number, list_price number, min_price number,
    max_discount_pct number, tax_inclusive varchar2(1), price_source varchar2(10));
  type t_calc is record (
    -- inputs
    quantity number, unit_price number, discount_pct number, rule_discount_pct number, tax_inclusive varchar2(1),
    tax_rate number, cess_pct number, supply_type varchar2(10), currency_code varchar2(3),
    -- outputs
    gross_amount number, discount_amount number, taxable_amount number, cgst_amount number, sgst_amount number,
    igst_amount number, cess_amount number, vat_amount number, tax_amount number, line_total number);

  -- INTRA, INTER, EXPORT_LUT, EXPORT_PAY, SEZ_LUT, SEZ_PAY, VAT or NONE.
  function  supply_type(p_company_id in number, p_customer_id in number, p_ship_to_id in number default null) return varchar2;
  -- GST place of supply: the two-digit state code ('96' for supplies outside India); null outside GST.
  function  place_of_supply(p_company_id in number, p_customer_id in number, p_ship_to_id in number default null) return varchar2;
  function  zero_rated(p_supply_type in varchar2) return boolean;

  function  resolve(p_company_id in number, p_customer_id in number, p_item_id in number, p_unit_id in number,
                    p_qty in number, p_currency in varchar2, p_date in date) return t_price;
  procedure rule_discount(p_company_id in number, p_customer_id in number, p_item_id in number, p_qty in number,
                          p_amount in number, p_date in date, p_rule_id out number, p_pct out number);
  -- Sales tax code of an item (Sales item tax data, else the item default tax code), its HSN/SAC and cess.
  procedure item_tax(p_company_id in number, p_item_id in number, p_tax_id out number, p_hsn out varchar2, p_cess out number);
  -- Item minimum selling price per line unit in the document currency (null when none).
  function  item_min_price(p_company_id in number, p_item_id in number, p_unit_id in number, p_currency in varchar2, p_date in date) return number;
  procedure calc(c in out nocopy t_calc);
  -- Null when the line is within the pricing policy; otherwise the reasons approval is needed.
  function  policy_reason(p_company_id in number, p_rep_id in number, p_item_id in number, p_unit_id in number,
                          p_currency in varchar2, p_date in date, p_list_price in number, p_unit_price in number,
                          p_discount_pct in number, p_rule_discount_pct in number, p_min_price in number,
                          p_max_discount_pct in number) return varchar2;
  function  effective_discount(p_discount_pct in number, p_rule_discount_pct in number) return number;
  -- Price lookup for pages: JSON {price, list_price, source, price_list, min_price, max_discount_pct, tax_inclusive}.
  function  quote_price_json(p_company_id in number, p_customer_id in number, p_item_id in number, p_unit_id in number,
                             p_qty in number, p_currency in varchar2, p_date in date default trunc(sysdate)) return clob;
end AFD_SAL_PRICE;
/
create or replace package body AFD_SAL_PRICE as

  function zero_rated(p_supply_type in varchar2) return boolean is
  begin
    return p_supply_type in ('EXPORT_LUT','SEZ_LUT','NONE');
  end;

  function supply_type(p_company_id in number, p_customer_id in number, p_ship_to_id in number default null) return varchar2 is
    s AFD_SAL_SETTINGS%rowtype; c AFD_SAL_CUSTOMERS%rowtype; l_state varchar2(2);
  begin
    s := AFD_SAL.settings(p_company_id);
    if s.tax_regime = 'NONE' then return 'NONE'; end if;
    if s.tax_regime = 'VAT' then return 'VAT'; end if;
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id and company_id = p_company_id;
    if c.customer_type = 'EXPORT' then return case when s.lut_reference is not null then 'EXPORT_LUT' else 'EXPORT_PAY' end; end if;
    if c.customer_type = 'SEZ' or c.gst_reg_type = 'SEZ' then return case when s.lut_reference is not null then 'SEZ_LUT' else 'SEZ_PAY' end; end if;
    l_state := place_of_supply(p_company_id, p_customer_id, p_ship_to_id);
    if s.company_state_code is null then
      AFD_CORE.fail('Enter the company GSTIN and state code under Sales > Settings before creating GST documents.');
    end if;
    return case when l_state = s.company_state_code then 'INTRA' else 'INTER' end;
  exception when no_data_found then AFD_CORE.fail('Customer not found in this company.');
  end;

  function place_of_supply(p_company_id in number, p_customer_id in number, p_ship_to_id in number default null) return varchar2 is
    s AFD_SAL_SETTINGS%rowtype; c AFD_SAL_CUSTOMERS%rowtype; l_state varchar2(2); l_cty varchar2(2);
  begin
    s := AFD_SAL.settings(p_company_id);
    if s.tax_regime <> 'GST_IN' then return null; end if;
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id and company_id = p_company_id;
    if p_ship_to_id is not null then
      select max(state_code), max(country_code) into l_state, l_cty from AFD_SAL_CUST_ADDRESSES
       where address_id = p_ship_to_id and customer_id = p_customer_id;
    end if;
    l_cty := nvl(l_cty, c.country_code);
    if l_cty <> 'IN' or c.customer_type = 'EXPORT' then return '96'; end if;
    l_state := nvl(l_state, c.state_code);
    if l_state is null then AFD_CORE.fail('The customer or ship-to address has no state code (GST place of supply).'); end if;
    return l_state;
  exception when no_data_found then AFD_CORE.fail('Customer not found in this company.');
  end;

  function conv(p_company_id in number, p_item_id in number, p_from in number, p_to in number, p_qty in number) return number is
  begin
    return AFD_CORE.convert_qty(p_company_id, p_item_id, p_from, p_to, p_qty);
  exception when others then
    if sqlcode = -20000 then return null; end if;   -- no conversion defined between the units
    raise;
  end;

  function resolve(p_company_id in number, p_customer_id in number, p_item_id in number, p_unit_id in number,
                   p_qty in number, p_currency in varchar2, p_date in date) return t_price is
    r t_price; c AFD_SAL_CUSTOMERS%rowtype; l_q number; l_f number;
  begin
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id and company_id = p_company_id;
    for x in (select pl.price_list_id, pl.tax_inclusive, ln.price_line_id, ln.unit_id, ln.min_qty, ln.unit_price, ln.min_price,
                     ln.max_discount_pct
                from AFD_SAL_PRICE_LISTS pl join AFD_SAL_PRICE_LINES ln on ln.price_list_id = pl.price_list_id
               where pl.company_id = p_company_id and pl.status = 'ACTIVE' and ln.status = 'ACTIVE'
                 and pl.currency_code = p_currency and ln.item_id = p_item_id
                 and p_date between pl.valid_from and nvl(pl.valid_to, date '9999-12-31')
                 and p_date between nvl(ln.valid_from, date '1900-01-01') and nvl(ln.valid_to, date '9999-12-31')
                 and (pl.list_scope in ('STANDARD','PROMOTION')
                      or (pl.list_scope = 'CUSTOMER' and pl.customer_id = c.customer_id)
                      or (pl.list_scope = 'GROUP' and pl.customer_group_id = c.group_id))
               order by case pl.list_scope when 'CUSTOMER' then 1 when 'GROUP' then 2 when 'PROMOTION' then 3
                             else case when pl.price_list_id = c.price_list_id then 4 else 5 end end,
                        pl.priority, case when ln.unit_id = p_unit_id then 0 else 1 end, ln.min_qty desc, ln.price_line_id) loop
      l_q := conv(p_company_id, p_item_id, p_unit_id, x.unit_id, p_qty);
      l_f := conv(p_company_id, p_item_id, p_unit_id, x.unit_id, 1);
      if l_q is not null and l_q >= x.min_qty then
        r.price_list_id := x.price_list_id;
        r.price_line_id := x.price_line_id;
        r.unit_price := round(x.unit_price * l_f, 6);
        r.list_price := r.unit_price;
        r.min_price := case when x.min_price is not null then round(x.min_price * l_f, 6) end;
        r.max_discount_pct := x.max_discount_pct;
        r.tax_inclusive := x.tax_inclusive;
        r.price_source := 'LIST';
        return r;
      end if;
    end loop;
    r.tax_inclusive := 'N';
    r.price_source := 'MANUAL';
    return r;
  exception when no_data_found then AFD_CORE.fail('Customer not found in this company.');
  end;

  procedure rule_discount(p_company_id in number, p_customer_id in number, p_item_id in number, p_qty in number,
                          p_amount in number, p_date in date, p_rule_id out number, p_pct out number) is
    c AFD_SAL_CUSTOMERS%rowtype; l_cat number;
  begin
    select * into c from AFD_SAL_CUSTOMERS where customer_id = p_customer_id;
    select category_id into l_cat from AFD_ITEMS where item_id = p_item_id;
    select max(rule_id) keep (dense_rank first order by discount_pct desc, rule_id),
           max(discount_pct)
      into p_rule_id, p_pct
      from AFD_SAL_DISCOUNT_RULES r
     where r.company_id = p_company_id and r.status = 'ACTIVE'
       and p_date between r.valid_from and nvl(r.valid_to, date '9999-12-31')
       and ((r.scope = 'ALL') or (r.scope = 'CUSTOMER' and r.customer_id = c.customer_id)
            or (r.scope = 'GROUP' and r.customer_group_id = c.group_id) or (r.scope = 'ITEM' and r.item_id = p_item_id)
            or (r.scope = 'CATEGORY' and r.category_id = l_cat))
       and ((r.basis = 'QTY' and nvl(p_qty, 0) >= r.min_value) or (r.basis = 'AMOUNT' and nvl(p_amount, 0) >= r.min_value));
    p_pct := nvl(p_pct, 0);
  end;

  procedure item_tax(p_company_id in number, p_item_id in number, p_tax_id out number, p_hsn out varchar2, p_cess out number) is
  begin
    select nvl(t.sales_tax_id, i.default_tax_id),
           nvl(t.hsn_sac_code, case when regexp_like(i.tariff_code, '^[0-9]{4}([0-9]{2}){0,2}$') then i.tariff_code end),
           nvl(t.cess_pct, 0)
      into p_tax_id, p_hsn, p_cess
      from AFD_ITEMS i left join AFD_SAL_ITEM_TAX t on t.item_id = i.item_id
     where i.item_id = p_item_id and i.company_id = p_company_id;
  exception when no_data_found then AFD_CORE.fail('Item not found in this company.');
  end;

  function item_min_price(p_company_id in number, p_item_id in number, p_unit_id in number, p_currency in varchar2, p_date in date) return number is
    t AFD_SAL_ITEM_TAX%rowtype; l_base number; l_f number;
  begin
    select * into t from AFD_SAL_ITEM_TAX where item_id = p_item_id and company_id = p_company_id;
    if t.min_sell_price is null then return null; end if;
    select base_unit_id into l_base from AFD_ITEMS where item_id = p_item_id;
    l_f := conv(p_company_id, p_item_id, p_unit_id, l_base, 1);
    if l_f is null then return null; end if;
    return round(t.min_sell_price * l_f
                 * AFD_CORE.fx_rate(p_company_id, nvl(t.min_price_currency, AFD_CORE.base_currency(p_company_id)), p_currency, p_date), 6);
  exception when no_data_found then return null;
  end;

  function effective_discount(p_discount_pct in number, p_rule_discount_pct in number) return number is
  begin
    return round(100 * (1 - (1 - nvl(p_discount_pct, 0) / 100) * (1 - nvl(p_rule_discount_pct, 0) / 100)), 6);
  end;

  procedure calc(c in out nocopy t_calc) is
    l_rate number := nvl(c.tax_rate, 0); l_cess number := nvl(c.cess_pct, 0); l_net number; l_zero boolean;
    function r(p in number) return number is begin return AFD_CORE.round_amt(p, c.currency_code); end;
  begin
    if c.quantity is null or c.quantity <= 0 then AFD_CORE.fail('The quantity must be greater than zero.'); end if;
    if nvl(c.unit_price, 0) < 0 then AFD_CORE.fail('The price cannot be negative.'); end if;
    c.gross_amount := r(c.quantity * nvl(c.unit_price, 0));
    c.discount_amount := r(c.gross_amount * effective_discount(c.discount_pct, c.rule_discount_pct) / 100);
    l_net := c.gross_amount - c.discount_amount;
    l_zero := zero_rated(c.supply_type);
    if l_zero then l_rate := 0; l_cess := 0; end if;
    if c.supply_type = 'VAT' then l_cess := 0; end if;
    if nvl(c.tax_inclusive, 'N') = 'Y' and l_rate + l_cess > 0 then
      c.taxable_amount := r(l_net / (1 + (l_rate + l_cess) / 100));
    else
      c.taxable_amount := l_net;
    end if;
    c.cgst_amount := 0; c.sgst_amount := 0; c.igst_amount := 0; c.cess_amount := 0; c.vat_amount := 0;
    if c.supply_type = 'INTRA' then
      c.cgst_amount := r(c.taxable_amount * l_rate / 200);
      c.sgst_amount := r(c.taxable_amount * l_rate / 200);
    elsif c.supply_type in ('INTER','EXPORT_PAY','SEZ_PAY') then
      c.igst_amount := r(c.taxable_amount * l_rate / 100);
    elsif c.supply_type = 'VAT' then
      c.vat_amount := r(c.taxable_amount * l_rate / 100);
    end if;
    if c.supply_type in ('INTRA','INTER','EXPORT_PAY','SEZ_PAY') then
      c.cess_amount := r(c.taxable_amount * l_cess / 100);
    end if;
    c.tax_amount := c.cgst_amount + c.sgst_amount + c.igst_amount + c.cess_amount + c.vat_amount;
    if nvl(c.tax_inclusive, 'N') = 'Y' and l_rate + l_cess > 0 then
      c.taxable_amount := l_net - c.tax_amount;
    end if;
    c.line_total := c.taxable_amount + c.tax_amount;
  end;

  function policy_reason(p_company_id in number, p_rep_id in number, p_item_id in number, p_unit_id in number,
                         p_currency in varchar2, p_date in date, p_list_price in number, p_unit_price in number,
                         p_discount_pct in number, p_rule_discount_pct in number, p_min_price in number,
                         p_max_discount_pct in number) return varchar2 is
    s AFD_SAL_SETTINGS%rowtype; l_rep_max number; l_net number; l_eff number; l_vs_list number; l_item_min number; l varchar2(400);
  begin
    s := AFD_SAL.settings(p_company_id);
    if p_rep_id is not null then
      select max(max_discount_pct) into l_rep_max from AFD_SAL_REPS where rep_id = p_rep_id;
    end if;
    l_rep_max := nvl(l_rep_max, s.max_rep_discount_pct);
    l_eff := effective_discount(p_discount_pct, p_rule_discount_pct);
    l_net := nvl(p_unit_price, 0) * (1 - l_eff / 100);
    l_vs_list := case when nvl(p_list_price, 0) > 0 then round(100 * (1 - l_net / p_list_price), 4) else l_eff end;
    if nvl(p_discount_pct, 0) > l_rep_max then
      l := l || 'Manual discount ' || p_discount_pct || '% exceeds the representative limit ' || l_rep_max || '%. ';
    end if;
    if p_max_discount_pct is not null and l_vs_list > p_max_discount_pct then
      l := l || 'Discount ' || round(l_vs_list, 2) || '% exceeds the price list maximum ' || p_max_discount_pct || '%. ';
    end if;
    if p_min_price is not null and l_net < p_min_price then
      l := l || 'Net price ' || round(l_net, 4) || ' is below the price list minimum ' || p_min_price || '. ';
    end if;
    l_item_min := item_min_price(p_company_id, p_item_id, p_unit_id, p_currency, p_date);
    if l_item_min is not null and l_net < l_item_min then
      l := l || 'Net price ' || round(l_net, 4) || ' is below the item minimum selling price ' || l_item_min || '. ';
    end if;
    return trim(l);
  end;

  function quote_price_json(p_company_id in number, p_customer_id in number, p_item_id in number, p_unit_id in number,
                            p_qty in number, p_currency in varchar2, p_date in date default trunc(sysdate)) return clob is
    p t_price; l clob; l_rule number; l_pct number;
  begin
    if not AFD_SAL.has_cap(p_company_id, 'VIEWER') then AFD_CORE.fail('Not authorized.', -20100); end if;
    AFD_SAL.assert_customer(p_customer_id);
    p := resolve(p_company_id, p_customer_id, p_item_id, p_unit_id, p_qty, p_currency, p_date);
    rule_discount(p_company_id, p_customer_id, p_item_id, p_qty, p_qty * nvl(p.unit_price, 0), p_date, l_rule, l_pct);
    select json_object('price' value p.unit_price, 'list_price' value p.list_price, 'source' value p.price_source,
                       'price_list' value (select list_code from AFD_SAL_PRICE_LISTS where price_list_id = p.price_list_id),
                       'min_price' value p.min_price, 'max_discount_pct' value p.max_discount_pct,
                       'tax_inclusive' value p.tax_inclusive, 'rule_discount_pct' value l_pct returning clob)
      into l from dual;
    return l;
  end;
end AFD_SAL_PRICE;
/
