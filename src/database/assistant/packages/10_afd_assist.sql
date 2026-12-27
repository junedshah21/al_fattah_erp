-- purpose: Help Centre and the deterministic ERP Assistant (ERP-DEV-2.0, phase H).
-- Help articles are reviewed source data kept in this package (versioned with the code, not editable from the
-- application). The assistant answers only from fixed catalogues: the help articles, the AFD_BI metrics and the
-- read-only tools of AFD_AI_TOOLS (run through AFD_AI.invoke on the PREVIEW channel - the user asking for a report -
-- which checks the user's capability in the company and logs the call without its inputs; the ASSISTANT channel stays
-- reserved for a connected language model and is refused while none is connected). It never writes, posts, approves or deletes anything: a request to change data
-- is answered with the page where the user can do it themselves. No language model is called (AFD_AI.assistant_status
-- stays NOT_CONNECTED); the same question always gives the same answer for the same data. The question text is not
-- stored.
create or replace package AFD_ASSIST authid definer as
  c_max_question constant pls_integer := 300;
  function help_index_html(p_module in varchar2 default null) return clob;
  function help_search_html(p_query in varchar2) return clob;
  function help_article_html(p_code in varchar2) return clob;
  -- Help articles of a page (for "Help for this page" links): JSON array of article codes.
  function articles_for_page(p_page_id in number) return varchar2;
  function article_count return number;
  -- links to the help articles of one page, and of the articles whose title starts with a letter (for page guides and A-Z)
  function article_links_for_page(p_page_id in number) return varchar2;
  function article_links_by_letter(p_letter in varchar2) return varchar2;
  -- Deterministic answer (HTML) to one question about one company.
  function answer_html(p_question in varchar2, p_company_id in number) return clob;
  -- How the answer was found: HELP, METRIC, TOOL, REFUSED_WRITE, NO_MATCH (used by the tests).
  function answer_kind(p_question in varchar2) return varchar2;
  function examples_html return clob;
  function status_html return clob;
end AFD_ASSIST;
/
create or replace package body AFD_ASSIST as

  ---------------------------------------------------------------- help articles
  type t_art is record (code varchar2(30), module varchar2(20), title varchar2(120), page number, keywords varchar2(400),
                        summary varchar2(600), steps varchar2(2000));
  type t_arts is table of t_art;
  type t_rule is record (pattern varchar2(400), kind varchar2(10), target varchar2(200));
  type t_rules is table of t_rule;

  function arts return t_arts is
    l t_arts := t_arts();
    procedure a(c varchar2, m varchar2, t varchar2, p number, k varchar2, s varchar2, st varchar2) is
    begin
      l.extend; l(l.count).code := c; l(l.count).module := m; l(l.count).title := t; l(l.count).page := p;
      l(l.count).keywords := k; l(l.count).summary := s; l(l.count).steps := st;
    end;
  begin
    -- Configuration
    a('CFG_COMPANY', 'CONFIGURATION', 'Companies and branches', 1020, 'company companies legal entity branch branches location',
      'Each company is a separate legal entity with its own base currency, masters and documents.',
      'Open Legal Entities / Companies to add or review a company.|Open Branches & Locations to add its branches.|'
      || 'Give users access to the company in Company & Branch Access.');
    a('CFG_USERS', 'CONFIGURATION', 'Users, roles and company access', 1130, 'user users role roles permission access invite',
      'Users see only the companies and branches they are given, with the capabilities of their roles in each module.',
      'Open User Management to add or invite users.|Open Roles & Permissions to review roles.|'
      || 'Open Company & Branch Access to grant a company. Module access (Sales, Purchase, Inventory, Finance) is given on each module''s access page.');
    a('CFG_YEARS', 'CONFIGURATION', 'Financial years and accounting periods', 1250, 'financial year fiscal year period periods calendar',
      'Financial years define the reporting year; Finance posts into open accounting periods.',
      'Open Financial Years and add the year with its start and end dates.|Open Accounting Periods to review its periods.|'
      || 'Finance closes and locks periods from Period close.');
    a('CFG_APPROVALS', 'CONFIGURATION', 'Approval workflows', 1190, 'approval workflow approver limits delegation',
      'Approval workflows decide which documents need approval and who approves them.',
      'Open Approval Workflows, Approval Levels and Approval Limits to review the rules.|'
      || 'Use Delegation Management when an approver is away.|Nobody approves their own submission.');
    -- Sales
    a('SAL_CUSTOMER', 'SALES', 'Add a customer', 20107, 'customer customers new customer client gstin credit limit',
      'Customers carry tax registration, payment terms, credit limit and price list.',
      'Open Customers and choose New customer.|Enter the legal name, tax registration and address.|'
      || 'Set payment terms, credit limit and price list.|Submit for approval when your settings require it.');
    a('SAL_ORDER', 'SALES', 'From enquiry to sales order', 20400, 'quotation quote enquiry sales order order confirm credit',
      'An enquiry becomes a quotation, an accepted quotation becomes a sales order; confirming the order checks the customer''s credit.',
      'Record the request in Enquiries, or start directly in Quotations.|Convert the accepted quotation to an order.|'
      || 'Open Sales orders, check prices and quantities and confirm.|An order over the credit limit waits for a credit decision in Credit control.|'
      || 'A quotation or order is not revenue: revenue is recorded only when an invoice is posted.');
    a('SAL_DISPATCH', 'SALES', 'Pick, deliver and dispatch', 20510, 'dispatch delivery deliver pick pick list shipping',
      'Confirmed orders are picked and delivered; the delivery takes the stock out of Inventory.',
      'Open Pick lists and create a pick list for the order.|Open Deliveries and create the delivery.|'
      || 'Post the delivery; Inventory issues the stock at its cost.');
    a('SAL_INVOICE', 'SALES', 'Sales invoices', 20600, 'invoice invoices billing bill sales invoice post invoice e-invoice',
      'A posted sales invoice is the revenue document; when Finance is active it creates the receivable and the ledger entries.',
      'Open Sales invoices and open or create the invoice for the delivery.|Check tax, totals and due date.|'
      || 'Post the invoice.|Corrections are made with credit or debit notes, not by editing a posted invoice.');
    a('SAL_RETURN', 'SALES', 'Sales returns and credit notes', 20700, 'return returns credit note refund sales return',
      'Returned goods come back into stock; the credit note reduces what the customer owes.',
      'Open Sales returns and record the return.|Receive the goods back into stock.|Issue the credit note from Credit and debit notes.');
    a('SAL_PRICING', 'SALES', 'Prices and discounts', 20200, 'price prices price list discount pricing',
      'Prices come from price lists and discount rules; Price check shows the price a customer would get.',
      'Open Price lists to maintain prices.|Open Discount rules for discounts.|Use Price check to test a customer and item.');
    -- Purchase
    a('PUR_SUPPLIER', 'PURCHASE', 'Add a supplier', 30020, 'supplier suppliers vendor vendors new supplier',
      'Suppliers are approved before orders can be issued to them.',
      'Open Suppliers and add the supplier with tax registration and payment terms.|Submit it for approval.|'
      || 'Approved suppliers appear in the Approved supplier list.');
    a('PUR_REQUISITION', 'PURCHASE', 'Raise a purchase requisition', 30030, 'requisition requisitions request indent need purchase request',
      'A requisition asks for goods or services; it is not an expense and creates no accounting entry.',
      'Open Requisitions and create a requisition with items, quantities and need-by date.|Submit it for approval.|'
      || 'Approved requisitions are sourced in the Sourcing workbench or through RFQs.');
    a('PUR_ORDER', 'PURCHASE', 'Purchase orders', 30050, 'purchase order po orders issue order buy',
      'A purchase order commits to buy; it is not an expense. The cost is recorded when goods are received and invoiced.',
      'Open Purchase orders and create or open the order.|Submit it for approval.|Issue the approved order to the supplier.');
    a('PUR_RECEIPT', 'PURCHASE', 'Receive goods against an order', 30069, 'receive receipt grn goods receipt inspection delivery from supplier',
      'Receipts bring goods into stock; Finance records goods received not yet invoiced.',
      'Open Receive against order and choose the order.|Enter the quantities received.|Items that need inspection go to the Inspection queue.');
    a('PUR_INVOICE', 'PURCHASE', 'Register and match a supplier invoice', 30092, 'supplier invoice bill match matching three way exception',
      'Supplier invoices are matched to the order and receipt; differences become exceptions to resolve.',
      'Open Register supplier invoice and enter the supplier''s invoice.|Review the match result.|Resolve differences in Invoice exceptions.');
    -- Inventory
    a('INV_AVAILABILITY', 'INVENTORY', 'Check stock availability', 40200, 'stock availability available on hand quantity where is',
      'Availability shows on-hand, allocated and free quantity by warehouse and location.',
      'Open Stock availability and search for the item.|Open Stock by location for the locations.|Use Scan and find with a barcode.');
    a('INV_DOCUMENTS', 'INVENTORY', 'Receipts, issues, transfers and adjustments', 40303,
      'stock document receipt issue transfer adjustment write off move stock',
      'Every stock movement is a stock document; posting it updates the stock ledger.',
      'Open New stock document and choose the document type.|Add items, quantities and locations.|Post the document.|'
      || 'Adjustments and write-offs may need approval.');
    a('INV_COUNT', 'INVENTORY', 'Stock counts', 40600, 'count counting stock take stocktake cycle count physical',
      'A stock count compares counted and recorded quantities and posts the differences as adjustments.',
      'Open Stock counts and create a count.|Enter counted quantities.|Review differences and post.');
    a('INV_REPLENISH', 'INVENTORY', 'Replenishment and reorder', 40700, 'reorder replenish replenishment low stock safety stock',
      'Replenishment recommends what to order or transfer when stock falls below its reorder level.',
      'Open Replenishment and review the recommendations.|Open a recommendation to act on it in Purchase or as a transfer.');
    a('INV_VALUATION', 'INVENTORY', 'Stock valuation', 40210, 'valuation stock value cost costing average fifo',
      'Stock is valued at the Inventory costing method of the company; Finance uses the same cost.',
      'Open Stock valuation for value by item and warehouse.|Open Finance value events for the values sent to Finance.');
    -- Finance
    a('FIN_SETUP', 'FINANCE', 'Set up and activate Finance', 50010, 'finance setup activate activation go live chart of accounts go-live',
      'Finance starts in setup. Activation needs a chart of accounts, the account roles mapped and the settings saved.',
      'Open Finance setup and choose the company; the page lists what is missing.|Review Finance settings (go-live date, approvals).|'
      || 'Check the Chart of accounts and map the Account roles.|Add bank and cash accounts.|Activate Finance.|'
      || 'Business events dated before the go-live date are historical: they are never posted automatically.');
    a('FIN_JOURNAL', 'FINANCE', 'Enter a manual journal', 50100, 'journal journals manual journal entry debit credit post jv',
      'A journal needs equal debits and credits. Depending on the settings it is posted directly or after approval.',
      'Open Journals and choose New journal.|Enter the date and description; leave the currency empty for the base currency.|'
      || 'Add the lines: account and debit or credit amount.|Submit or post. An unbalanced journal is refused.|'
      || 'A posted journal is corrected by reversing it, never by editing.');
    a('FIN_RECURRING', 'FINANCE', 'Recurring journals', 50070, 'recurring journal template monthly rent repeat',
      'A recurring template creates the same journal every period when it is run.',
      'Open Recurring journals and create a template with its frequency.|Add the lines.|Run it; each period is posted only once.');
    a('FIN_VOUCHER', 'FINANCE', 'Payments and receipts', 50200, 'payment receipt pay receive voucher advance refund bank payment',
      'Payments and receipts move money through a bank or cash account and create open items for the party.',
      'Open Payments and receipts and choose New payment or receipt.|Choose the type, bank account, party and amount.|'
      || 'Post it.|Settle it against invoices in Receivables and payables.');
    a('FIN_SETTLE', 'FINANCE', 'Settle open items', 50210, 'settle settlement allocate allocation open item receivable payable outstanding',
      'Open items of a party are settled against each other; an allocation can be undone.',
      'Open Receivables and payables and open the item.|Choose the items to settle against and the amount.|'
      || 'To undo, open Allocations and undo the allocation with a reason.');
    a('FIN_BANK', 'FINANCE', 'Bank statements and reconciliation', 50310, 'bank reconciliation statement import match brs',
      'Imported statement lines are matched with ledger entries; the reconciliation shows what is not matched yet.',
      'Open Import bank statement and import the file.|Run automatic matching, then match the rest manually.|'
      || 'Open Bank reconciliation to review unmatched items.');
    a('FIN_INTEGRATION', 'FINANCE', 'How other modules post to Finance', 50400, 'integration event events monitor posting automatic historical cogs',
      'Purchase, Inventory and Sales send business events; each is posted exactly once. Requisitions, purchase orders, quotations and sales orders create no entries.',
      'Open Integration monitor to see events and their status.|Preview the journal of an event.|'
      || 'Historical events (before go-live) are posted only on request, with a reason.|Retry an event after fixing its cause.');
    a('FIN_CLOSE', 'FINANCE', 'Close a period', 50500, 'close period closing month end lock reopen checklist year end',
      'Closing runs a checklist; findings are resolved or waived with a reason before the period is closed and locked.',
      'Open Period close and run the checklist.|Resolve each finding, or waive it with a reason.|'
      || 'Close the period, then lock it.|Use Year close at the end of the financial year.');
    a('FIN_ASSETS', 'FINANCE', 'Fixed assets', 50600, 'asset assets fixed asset depreciation capitalise dispose disposal',
      'Assets are created, capitalised, depreciated monthly and disposed of with the gain or loss posted.',
      'Set up Asset categories with accounts and method.|Create the asset in New fixed asset.|Capitalise it.|'
      || 'Depreciation is run from Period close.|Dispose of it with the proceeds.');
    a('FIN_REPORTS', 'FINANCE', 'Financial reports', 50800, 'report reports trial balance ledger profit loss balance sheet cash flow ageing',
      'Statements come from posted journals in the base currency, with drill-down to the ledger and source documents.',
      'Open Financial reports.|Choose the report and the company and dates.|Select an account to open its ledger.');
    a('FIN_TAX', 'FINANCE', 'Tax rules (GST, withholding)', 50055, 'tax gst cgst sgst igst utgst cess itc rcm tds tcs withholding',
      'Tax rules map tax components to accounts; withholding sections define TDS and TCS.',
      'Open Tax rules to map each component.|Open Withholding sections for TDS and TCS.|'
      || 'Review the Tax summary report. Statutory returns need review by a qualified professional.');
    a('FIN_APPROVALS', 'FINANCE', 'Finance approvals', 50050, 'approve approval inbox pending approvals finance approval',
      'Documents waiting for you are in the Finance approval inbox. Nobody approves their own submission.',
      'Open Finance approval inbox.|Open the document and decide.|A document you submitted shows that you cannot act on it.');
    -- Analytics and help
    a('BI_DASHBOARD', 'ANALYTICS', 'Executive dashboard', 60000, 'dashboard kpi key figures executive analytics chart',
      'Key figures of every module you can see, with charts per module.',
      'Open Analytics and choose the company.|Point at a figure to read its definition.|Select it to open the module analytics.');
    a('BI_METRICS', 'ANALYTICS', 'How figures are calculated', 60900, 'metric metrics definition calculated formula',
      'Every figure on the dashboards has a written definition.',
      'Open Metric definitions.');
    a('HELP_ASSISTANT', 'HELP', 'What the assistant can do', 70100, 'assistant ask question help chatbot ai',
      'The assistant answers questions from help articles, defined figures and read-only reports, for the companies you can see. It never changes data.',
      'Open the Assistant and choose the company.|Ask a question, for example "cash balance" or "how do I post a journal".|'
      || 'Each answer names its source.');
    return l;
  end;

  ---------------------------------------------------------------- helpers
  function url(p_page in number) return varchar2 is
  begin
    return apex_page.get_url(p_page => p_page);
  exception when others then
    return 'f?p=&APP_ID.:' || p_page || ':&SESSION.';
  end;

  function norm(p in varchar2) return varchar2 is
  begin
    return ' ' || trim(regexp_replace(lower(substr(p, 1, c_max_question)), '[^a-z0-9]+', ' ')) || ' ';
  end;

  function score(p_art in t_art, p_q in varchar2) return number is
    l_words apex_t_varchar2 := apex_string.split(trim(p_q), ' ');
    l_hay varchar2(4000) := ' ' || norm(p_art.keywords || ' ' || p_art.title) || ' ';
    n number := 0;
  begin
    for i in 1 .. l_words.count loop
      if length(l_words(i)) >= 3 and l_words(i) not in ('the','and','how','what','where','can','for','with','does','into','from','this','that','your')
      then
        if instr(l_hay, ' ' || l_words(i) || ' ') > 0 then n := n + 2;
        elsif instr(l_hay, ' ' || l_words(i)) > 0 then n := n + 1;
        end if;
      end if;
    end loop;
    return n;
  end;

  function steps_html(p_steps in varchar2) return varchar2 is
    l varchar2(4000) := '<ol class="af-help-steps">';
    s apex_t_varchar2 := apex_string.split(p_steps, '|');
  begin
    for i in 1 .. s.count loop l := l || '<li>' || apex_escape.html(s(i)) || '</li>'; end loop;
    return l || '</ol>';
  end;

  function card(p_art in t_art) return varchar2 is
  begin
    return '<a class="af-cfg-card" href="' || apex_escape.html_attribute(apex_page.get_url(p_page => 70001, p_items => 'P70001_CODE', p_values => p_art.code))
        || '"><span class="af-cfg-card__body"><strong>' || apex_escape.html(p_art.title) || '</strong><span>'
        || apex_escape.html(p_art.summary) || '</span></span><span class="fa fa-angle-right af-cfg-card__go" aria-hidden="true"></span></a>';
  end;

  ---------------------------------------------------------------- Help Centre
  function article_count return number is begin return arts().count; end;

  function help_index_html(p_module in varchar2 default null) return clob is
    l clob; d t_arts := arts; m varchar2(20);
  begin
    for i in 1 .. d.count loop
      if p_module is null or d(i).module = upper(p_module) then
        if m is null or m <> d(i).module then
          l := l || case when m is not null then '</div></section>' end || '<section class="af-help-group"><h2>'
                 || initcap(d(i).module) || '</h2><div class="af-cfg-grid">';
          m := d(i).module;
        end if;
        l := l || card(d(i));
      end if;
    end loop;
    return l || case when m is not null then '</div></section>' end;
  end;

  function help_search_html(p_query in varchar2) return clob is
    d t_arts := arts; q varchar2(400) := norm(p_query); l clob; type t_sc is table of number index by pls_integer; sc t_sc;
    best pls_integer; shown pls_integer := 0; g clob;
  begin
    if trim(q) is null then return help_index_html; end if;
    for i in 1 .. d.count loop sc(i) := score(d(i), q); end loop;
    while shown < 6 loop
      best := null;
      for i in 1 .. d.count loop
        if sc(i) > 0 and (best is null or sc(i) > sc(best)) then best := i; end if;
      end loop;
      exit when best is null;
      l := l || card(d(best)); sc(best) := 0; shown := shown + 1;
    end loop;
    g := AFD_HELP.search_pages_html(p_query);
    if shown = 0 and g is null then
      return '<p class="af-muted">No help article matches. Try other words, or browse the topics below.</p>' || help_index_html;
    end if;
    return case when shown > 0 then '<section class="af-help-group"><h2>Help articles</h2><div class="af-cfg-grid">' || l || '</div></section>' end
        || case when g is not null then '<section class="af-help-group"><h2>Page guides</h2>' || g || '</section>' end;
  end;

  function help_article_html(p_code in varchar2) return clob is
    d t_arts := arts;
  begin
    for i in 1 .. d.count loop
      if d(i).code = upper(p_code) then
        return '<article class="af-help-article"><p class="af-muted">' || initcap(d(i).module) || '</p><h2>' || apex_escape.html(d(i).title)
            || '</h2><p>' || apex_escape.html(d(i).summary) || '</p>' || steps_html(d(i).steps)
            || '<p><a class="t-Button t-Button--hot" href="' || apex_escape.html_attribute(url(d(i).page)) || '">Open the page</a></p></article>';
      end if;
    end loop;
    return '<p class="af-muted">This help article does not exist.</p>';
  end;

  function article_link(p_art in t_art) return varchar2 is
  begin
    return '<li><a href="' || apex_escape.html_attribute(apex_page.get_url(p_page => 70001, p_items => 'P70001_CODE', p_values => p_art.code))
        || '">' || apex_escape.html(p_art.title) || '</a> <span class="af-muted">' || apex_escape.html(p_art.summary) || '</span></li>';
  end;

  function article_links_for_page(p_page_id in number) return varchar2 is
    d t_arts := arts; l varchar2(4000);
  begin
    for i in 1 .. d.count loop
      if d(i).page = p_page_id then l := l || article_link(d(i)); end if;
    end loop;
    return case when l is not null then '<ul>' || l || '</ul>' end;
  end;

  function article_links_by_letter(p_letter in varchar2) return varchar2 is
    d t_arts := arts; l varchar2(32767);
  begin
    for i in 1 .. d.count loop
      if upper(substr(d(i).title, 1, 1)) = upper(substr(p_letter, 1, 1)) then l := l || article_link(d(i)); end if;
    end loop;
    return case when l is not null then '<section class="af-help-group"><h2>Help articles</h2><ul class="af-az-list">' || l || '</ul></section>' end;
  end;

  function articles_for_page(p_page_id in number) return varchar2 is
    d t_arts := arts; l varchar2(4000);
  begin
    for i in 1 .. d.count loop
      if d(i).page = p_page_id then l := l || case when l is not null then ',' end || '"' || d(i).code || '"'; end if;
    end loop;
    return '[' || l || ']';
  end;

  ---------------------------------------------------------------- assistant

  -- Ordered: the first matching rule answers. Patterns are matched on the normalised question (lower case, single
  -- spaces, padded with spaces).
  function rules return t_rules is
    l t_rules := t_rules();
    procedure r(p varchar2, k varchar2, t varchar2) is
    begin l.extend; l(l.count).pattern := p; l(l.count).kind := k; l(l.count).target := t; end;
  begin
    r(' cash flow ', 'HELP', null);   -- a report, answered by its help article
    r(' (cash|bank balance|cash balance|money in the bank) ', 'METRIC', 'FIN_CASH');
    r(' (receivables?|debtors|customers owe|owed to us) ', 'METRIC', 'FIN_RECEIVABLES');
    r(' (payables?|creditors|we owe|owe suppliers) ', 'METRIC', 'FIN_PAYABLES');
    r(' (profit|net income|earnings) ', 'METRIC', 'FIN_PROFIT_FYTD');
    r(' (stock value|inventory value|value of stock|value of inventory) ', 'METRIC', 'INV_STOCK_VALUE');
    r(' items in stock ', 'METRIC', 'INV_ITEMS_IN_STOCK');
    r(' (sales|invoiced|revenue|turnover) (this|the) (financial )?year ', 'METRIC', 'SAL_INVOICED_FYTD');
    r(' (ordered|purchases|purchased|spent) this month ', 'METRIC', 'PUR_ORDERED_MTD');
    r(' open purchase orders? ', 'METRIC', 'PUR_OPEN_ORDERS');
    r(' (top|best|biggest|largest) customers? ', 'TOOL', 'SAL_TOP_CUSTOMERS');
    r(' (top|best) (selling )?items? ', 'TOOL', 'SAL_TOP_ITEMS');
    r(' (top|biggest|largest) suppliers? | spend ', 'TOOL', 'PUR_SPEND_SUMMARY');
    r(' (purchase|requisitions?|po) .*approv| approv.* (purchase|requisitions?|po) ', 'TOOL', 'PUR_OPEN_APPROVALS');
    r(' approv', 'TOOL', 'SAL_PENDING_APPROVALS,PUR_OPEN_APPROVALS');
    r(' (low stock|below reorder|reorder|running out|out of stock) ', 'TOOL', 'INV_LOW_STOCK,INV_REORDER_RECOMMENDATIONS');
    r(' expir', 'TOOL', 'INV_NEAR_EXPIRY');
    r(' (slow moving|dead stock|non moving) ', 'TOOL', 'INV_SLOW_MOVING');
    r(' (overdue|late) deliver', 'TOOL', 'PUR_OVERDUE_DELIVERIES');
    r(' (backlog|backorders?) ', 'TOOL', 'SAL_BACKLOG');
    r(' (ageing|aging|overdue invoices?|exposure) ', 'TOOL', 'SAL_EXPOSURE_AGEING');
    r(' gst ', 'TOOL', 'SAL_GST_SUMMARY');
    r(' (sales )?returns? summary | returns ', 'TOOL', 'SAL_RETURNS_SUMMARY');
    r(' (pending transfers?|in transit) ', 'TOOL', 'INV_PENDING_TRANSFERS');
    r(' (representatives?|reps?|salesperson|salespeople) ', 'TOOL', 'SAL_REVENUE_BY_REP');
    r(' forecast ', 'TOOL', 'SAL_FORECAST');
    r(' open (sales )?orders? ', 'TOOL', 'SAL_OPEN_ORDERS');
    r(' warehouses? ', 'TOOL', 'INV_WAREHOUSE_OVERVIEW');
    r(' (inventory|stock) exceptions? ', 'TOOL', 'INV_EXCEPTIONS');
    r(' valuation ', 'TOOL', 'INV_VALUATION_SUMMARY');
    r(' (sales|invoiced|revenue|turnover) ', 'METRIC', 'SAL_INVOICED_MTD');   -- general: after the specific reports
    return l;
  end;

  function is_write_request(q in varchar2) return boolean is
  begin
    -- An instruction to change data (not a question about how to do it).
    return regexp_like(q, '^ (please )?(post|approve|reject|delete|remove|pay|submit|cancel|create|issue|confirm|dispatch|reverse|close|lock|reopen|'
                           || 'activate|suspend|write off|settle|transfer|change|update|edit|send|book|make|add|record|run|import|erase|void) ')
        or regexp_like(q, ' (can|could|would|will) you (please )?(post|approve|reject|delete|remove|pay|submit|cancel|create|issue|confirm|dispatch|'
                           || 'reverse|close|lock|reopen|activate|suspend|write off|settle|transfer|change|update|edit|send|book|make|add|record|run|import) ');
  end;

  function is_how_question(q in varchar2) return boolean is
  begin
    return regexp_like(q, '^ (how|where|what does|why|which page|help me|explain|show me how) ');
  end;

  function match(q in varchar2, p_kind out varchar2, p_target out varchar2) return boolean is
    rs t_rules := rules;
  begin
    for i in 1 .. rs.count loop
      if regexp_like(q, rs(i).pattern) then p_kind := rs(i).kind; p_target := rs(i).target; return true; end if;
    end loop;
    return false;
  end;

  function answer_kind(p_question in varchar2) return varchar2 is
    q varchar2(400) := norm(p_question); k varchar2(10); t varchar2(200); best number := 0; d t_arts := arts;
  begin
    if trim(q) is null then return 'NO_MATCH'; end if;
    if is_write_request(q) then return 'REFUSED_WRITE'; end if;
    if regexp_like(q, ' (what is|what are|what does|meaning of|define|definition of) ') and AFD_HELP.term_html(p_question) is not null then
      return 'GLOSSARY';
    end if;
    if not is_how_question(q) and match(q, k, t) and k <> 'HELP' then return k; end if;
    for i in 1 .. d.count loop best := greatest(best, score(d(i), q)); end loop;
    return case when best >= 2 then 'HELP' else 'NO_MATCH' end;
  end;

  function json_rows_html(p_json in clob) return clob is
    o json_object_t; rows_ json_array_t; r json_object_t; keys json_key_list; l clob; e json_element_t; v varchar2(4000);
  begin
    o := json_object_t.parse(p_json);
    if not o.get_boolean('ok') then
      return '<p class="af-muted">' || case o.get_string('outcome')
                when 'DENIED' then 'You do not have access to this in the company.'
                when 'DISABLED' then 'This report is switched off.'
                else 'This report could not be read (' || apex_escape.html(o.get_string('outcome')) || ').' end || '</p>';
    end if;
    rows_ := o.get_array('rows');
    if rows_ is null or rows_.get_size = 0 then return '<p class="af-muted">Nothing found.</p>'; end if;
    r := treat(rows_.get(0) as json_object_t);
    keys := r.get_keys;
    l := '<table class="af-fin-table af-assist-table"><thead><tr>';
    for k in 1 .. keys.count loop
      l := l || '<th scope="col">' || apex_escape.html(initcap(replace(keys(k), '_', ' '))) || '</th>';
    end loop;
    l := l || '</tr></thead><tbody>';
    for i in 0 .. least(rows_.get_size, 20) - 1 loop
      r := treat(rows_.get(i) as json_object_t);
      l := l || '<tr>';
      for k in 1 .. keys.count loop
        e := r.get(keys(k));
        if e is null or e.is_null then v := null;
        elsif e.is_number then v := to_char(r.get_number(keys(k)), 'FM999G999G999G990D' || case when r.get_number(keys(k)) = trunc(r.get_number(keys(k))) then '' else '00' end);
                               v := rtrim(v, '.');
        else v := r.get_string(keys(k));
        end if;
        l := l || '<td' || case when e is not null and e.is_number then ' class="af-num"' end || '>' || apex_escape.html(v) || '</td>';
      end loop;
      l := l || '</tr>';
    end loop;
    return l || '</tbody></table>' || case when rows_.get_size > 20 then '<p class="af-muted">First 20 rows shown.</p>' end;
  end;

  function source_line(p_text in varchar2) return varchar2 is
  begin
    return '<p class="af-assist-source"><span class="fa fa-info-circle" aria-hidden="true"></span> ' || p_text || '</p>';
  end;

  function help_answer(q in varchar2, p_intro in varchar2) return clob is
    d t_arts := arts; best pls_integer; sb number := 0; l clob;
  begin
    for i in 1 .. d.count loop
      if score(d(i), q) > sb then sb := score(d(i), q); best := i; end if;
    end loop;
    if best is null or sb < 2 then return null; end if;
    l := p_intro || '<h3>' || apex_escape.html(d(best).title) || '</h3><p>' || apex_escape.html(d(best).summary) || '</p>'
         || steps_html(d(best).steps)
         || '<p><a href="' || apex_escape.html_attribute(url(d(best).page)) || '">Open ' || apex_escape.html(d(best).title) || '</a></p>';
    return l || source_line('Source: help article "' || apex_escape.html(d(best).title) || '".');
  end;

  function answer_html(p_question in varchar2, p_company_id in number) return clob is
    q varchar2(400) := norm(p_question); k varchar2(10); t varchar2(200); v number; l clob; cur varchar2(3); n number;
    l_tools apex_t_varchar2; l_name varchar2(200); l_desc varchar2(1000); l_req number;
  begin
    if trim(q) is null then return '<p class="af-muted">Ask a question, or choose an example below.</p>'; end if;
    select count(*) into n from AFD_BI_COMPANIES_V where company_id = p_company_id;
    if n = 0 then return '<p class="af-muted">Choose a company you have access to.</p>'; end if;
    if is_write_request(q) then
      return '<p><strong>I only read and explain. I never post, approve, pay, delete or change anything.</strong> '
          || 'You can do it yourself on the right page:</p>'
          || nvl(help_answer(q, null), '<p>' || help_index_html || '</p>')
          || source_line('The assistant is read-only by design.');
    end if;
    -- "what is ..." / "what does ... mean": the glossary
    if regexp_like(q, ' (what is|what are|what does|meaning of|define|definition of) ') then
      l := AFD_HELP.term_html(p_question);
      if l is not null then return l || source_line('Source: Help Centre glossary.'); end if;
    end if;
    -- "what is ..." / "what does ... mean": the glossary
    if regexp_like(q, ' (what is|what are|what does|meaning of|define|definition of) ') then
      l := AFD_HELP.term_html(p_question);
      if l is not null then return l || source_line('Source: Help Centre glossary.'); end if;
    end if;
    if not is_how_question(q) and match(q, k, t) and k <> 'HELP' then
      if k = 'METRIC' then
        select max(base_currency) into cur from AFD_BI_COMPANIES_V where company_id = p_company_id;
        v := AFD_BI.metric(t, p_company_id);
        if v is null then
          l := '<p>This figure is not available: you have no access to its module in this company'
            || case when t like 'FIN%' then ', or Finance is not active there yet' end || '.</p>';
        else
          l := '<p class="af-assist-figure"><strong>' || apex_escape.html(cur || ' ' || to_char(v, 'FM999G999G999G990D00'))
            || '</strong></p>';
          if t in ('INV_ITEMS_IN_STOCK') then
            l := '<p class="af-assist-figure"><strong>' || to_char(v, 'FM999G999G990') || '</strong></p>';
          end if;
        end if;
        return l || '<p>' || apex_escape.html(regexp_substr(AFD_BI.catalog_html, '<code>' || t || '</code></td><td>([^<]*)</td>', 1, 1, null, 1)) || '</p>'
            || source_line('Source: metric ' || t || ' (see Metric definitions); as of today, base currency.');
      else
        l_tools := apex_string.split(t, ',');
        for i in 1 .. l_tools.count loop
          select max(tool_name), max(description), max(case when input_schema like '%"required"%' then 1 else 0 end)
            into l_name, l_desc, l_req from AFD_AI_TOOLS where tool_code = l_tools(i) and access_mode = 'READ';
          if l_name is not null and l_req = 0 then
            l := l || '<h3>' || apex_escape.html(l_name) || '</h3>'
                   || json_rows_html(AFD_AI.invoke(l_tools(i), p_company_id, '{}', 'PREVIEW'))
                   || source_line('Source: read-only report ' || l_tools(i) || ' - ' || apex_escape.html(l_desc));
          end if;
        end loop;
        return nvl(l, '<p class="af-muted">No report answers this.</p>');
      end if;
    end if;
    l := help_answer(q, null);
    if l is not null then
      n := 0;
      declare g clob := AFD_HELP.search_pages_html(p_question, null, 3); begin
        if g is not null then return l || '<h3>Page guides</h3>' || g; end if;
      end;
      return l;
    end if;
    declare g clob := AFD_HELP.search_pages_html(p_question, null, 4); begin
      if g is not null then
        return '<p>No help article matches, but these page guides do:</p>' || g
            || source_line('Source: page guides built from the application''s pages.');
      end if;
    end;
    return '<p>I could not match your question to a help article, a defined figure or a report. I answer only from these, '
        || 'so I do not guess.</p>' || examples_html;
  end;

  function examples_html return clob is
    l clob := '<div class="af-assist-examples"><p class="af-muted">Examples:</p><ul>';
    ex apex_t_varchar2 := apex_t_varchar2('cash balance', 'receivables', 'profit this year', 'stock value', 'top customers',
                                           'pending approvals', 'low stock', 'how do I post a journal', 'how do I close a period',
                                           'what is a three-way match',
                                           'how do I receive goods against an order');
  begin
    for i in 1 .. ex.count loop
      l := l || '<li><a href="' || apex_escape.html_attribute(apex_page.get_url(p_page => 70100, p_request => 'ASK',
                                    p_items => 'P70100_QUESTION', p_values => ex(i))) || '">' || apex_escape.html(ex(i)) || '</a></li>';
    end loop;
    return l || '</ul></div>';
  end;

  function status_html return clob is
  begin
    return '<p class="af-assist-status"><span class="fa fa-shield" aria-hidden="true"></span> Deterministic and read-only. '
        || 'Language model: ' || apex_escape.html(AFD_AI.assistant_status_text) || ' '
        || 'Answers come only from help articles, defined figures and read-only reports of the companies you can see. '
        || 'Your question is not stored.</p>';
  end;

end AFD_ASSIST;
/
