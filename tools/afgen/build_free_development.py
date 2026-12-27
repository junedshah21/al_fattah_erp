#!/usr/bin/env python3
"""Owner-only hosted Development Edition. Separate AFD_ schema objects; no Enterprise crypto calls."""
import pathlib, sys, html, re, json, zipfile, shutil
ROOT=pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"tools"/"afgen"))
import apexgen as A
import free_development as DEV
import apex_pages_config as C
import apex_pages_public as P
import apex_pages_platform as PL
import apex_crud as X
import purchase_pages as PUR
import inventory_pages as INV
import sales_pages as SAL
import finance_pages as FIN
import bi_pages as BI
import help_pages as HELP
from apxw import c,g
A.ROOT=ROOT
A.APP=ROOT/"apex"/"aferp-free-development"
A.DEFAULT_APP_ID=260301
A.APP_ALIAS="AL-FATTAH-DEV"
A.APP_NAME="Al Fattah ERP — Development"
if A.APP.exists():
    shutil.rmtree(A.APP)
A.REGISTRY.clear()
A.scaffold()
# Preserve the branded theme and security defaults. No custom SaaS lifecycle hooks.
app=A.application()
drop={"databaseSession","authentication","authorization","errorHandling","progressiveWebApp","javaScript"}
app.members=[m for m in app.members if getattr(m,"name",None) not in drop]
app.props["version"]="Development 1.2 - Theme and device settings, persistent masters"
app.members=[m for m in app.members if getattr(m,"name",None)!="css"]
# Application-level stylesheets: the base bundle and, as on the hosted application, the root-level module
# stylesheet (Inventory pages rely on it; Purchase pages keep their own page-level css/ link).
app.add(g("css",fileUrls=["#APP_FILES#css/aferp#MIN#.css?v=dev12",INV.APP_CSS_URL]))
app.add(g("authentication",scheme="@evaluation-accounts"),
        g("authorization",scheme="@evaluation-owner",runOnPublicPages=False),
        g("javaScript",fileUrls="#APP_FILES#js/aferp#MIN#.js?v=dev1"),
        g("progressiveWebApp",enable=True,appShortName="Al Fattah",installable=True,display="standalone",themeColor="#101B2D",backgroundColor="#F4F7FA"))
A.write("application.apx",A.render(app))
auth=c("authentication","evaluation-accounts",name="Oracle APEX Accounts (Development)",type="oracleApexAccounts")
auth.add(g("sessionSharing",type="app"),g("sessionNotValid",redirectTo="loginPage"),
         g("postLogout",redirectTo="url",url="f?p=&APP_ID.:LOGIN:0"))
A.write("shared-components/authentications.apx",A.render(auth))
guard=c("authorization","evaluation-owner",name="Development Owner Only",type="plSqlFunctionBody")
guard.add(g("settings",plsqlFunctionBody=A.plsql("return apex_authentication.is_authenticated and upper(:APP_USER) = 'AFERP_DEV_OWNER';")),
          g("error",errorMessage="Only the dedicated development account may use this application."),
          g("advanced",evaluationType="perPageView"))
A.write("shared-components/authorizations.apx",A.render(guard))
A.write("shared-components/themes/universal-theme/theme.apx",A.theme())
A.write("shared-components/static-files.apx",A.static_files())
# Isolate theme preference from existing ERP and eliminate original AJAX/crypto hooks.
js="""(function(){'use strict';var k='af-dev-theme',r=document.documentElement,m=window.matchMedia('(prefers-color-scheme: dark)');window.AF={applyTheme:function(x){x=['LIGHT','DARK','SYSTEM'].includes(x)?x:'SYSTEM';r.dataset.afTheme=x;r.classList.toggle('af-dark',x==='DARK'||(x==='SYSTEM'&&m.matches));try{localStorage.setItem(k,x)}catch(e){}}};var x='SYSTEM';try{x=localStorage.getItem(k)||x}catch(e){}AF.applyTheme(x);m.addEventListener('change',function(){AF.applyTheme(r.dataset.afTheme)});})();"""
for n in ["aferp.js","aferp.min.js"]:
    (A.APP/"shared-components"/"static-files"/"js"/n).write_text(js+"\n"+(ROOT/"src/ui/js/labaik-pwa.js").read_text())
for n in ["aferp.css","aferp.min.css"]:
    f=A.APP/"shared-components"/"static-files"/"css"/n
    f.write_text(f.read_text()+"\n"+(ROOT/"src/ui/css/labaik-pwa.css").read_text()+"""
/* Shared modular evaluation design system. */
.af-module-grid,.af-field-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,260px),1fr));gap:16px;margin:12px 0 24px}
.af-module-card,.af-field-card{min-width:0;display:flex;flex-direction:column;gap:10px;padding:18px;background:var(--af-surface,#fff);color:var(--af-text,#172b40);border:1px solid var(--af-border,#dce4e7);border-radius:14px;box-shadow:0 2px 8px rgba(16,27,45,.04);overflow-wrap:anywhere}
html.af-dark .af-module-card,html.af-dark .af-field-card{background:#16263a;color:#e8edf4;border-color:#33465a}
.af-module-card h2,.af-field-card h3{font-size:1rem;line-height:1.4;margin:0;color:inherit}
.af-module-card p,.af-field-card p{font-size:.875rem;line-height:1.5;margin:0;color:inherit}
.af-module-icon{font-size:22px;color:#137d68}html.af-dark .af-module-icon{color:#83dfc2}
.af-module-card .t-Button{align-self:flex-start;margin-top:auto;min-height:44px;white-space:normal}
.af-module-state{font-size:.75rem;font-weight:650;align-self:flex-start;padding:4px 8px;border:1px solid currentColor;border-radius:7px}
.af-module-range,.af-field-meta{font-size:.8rem;line-height:1.4;opacity:.85}
.af-related{margin:18px 0;border:1px solid var(--af-border,#dce4e7);border-radius:12px;padding:12px}
.af-related summary{cursor:pointer;font-weight:650;padding:6px;min-height:36px}
.af-related summary:focus-visible,.af-module-card a:focus-visible{outline:2px solid #16806e;outline-offset:3px}
.af-form-card .t-Form-label{font-weight:600;white-space:normal}
.af-form-card .t-Form-inputContainer input,.af-form-card .t-Form-inputContainer select,.af-form-card .t-Form-inputContainer textarea{max-width:100%;box-sizing:border-box}
.af-field-grid{gap:12px}.af-field-card{padding:14px;gap:6px}
.af-field-card h3{font-size:.925rem}.af-field-card .af-field-meta{display:block}
@media(max-width:767px){.af-module-grid,.af-field-grid{grid-template-columns:minmax(0,1fr);gap:10px}.af-module-card,.af-field-card{padding:14px}.af-related{padding:8px}.af-form-card .t-Button{white-space:normal;max-width:100%}}
@media(prefers-reduced-motion:reduce){.af-module-card,.af-field-card,.af-mobile-tab{animation:none!important;transition:none!important}}
""")
# Keep hosted theme correction in both normal and debug CSS bundles.
for n in ["aferp.css","aferp.min.css"]:
    f=A.APP/"shared-components"/"static-files"/"css"/n
    f.write_text(f.read_text()+"\n"+(ROOT/"src/ui/css/aferp-theme-fix.css").read_text())
# Global page is intentionally empty, no SaaS database session processes.
global_page=c("page",0,name="Global Page")
global_page.add(A.region_static("eval-ribbon","Evaluation environment",1,
  '<div class="af-env-ribbon" role="note">LABAIK Development · Persistent synthetic records · No commercial execution</div>'))
mobile_nav="""declare
  l_page number := :APP_PAGE_ID;
  l_out varchar2(32767);
  procedure tab(p_id number,p_label varchar2,p_icon varchar2,p_active boolean) is
  begin
    l_out:=l_out||'<a class="af-mobile-tab'||case when p_active then ' is-current' end||'" href="'||
      apex_escape.html_attribute(apex_page.get_url(p_page=>p_id))||'"'||case when p_active then ' aria-current="page"' end||
      '><span class="fa '||p_icon||'" aria-hidden="true"></span><span>'||p_label||'</span></a>';
  end;
begin
  if not apex_authentication.is_authenticated or upper(:APP_USER)<>'AFERP_DEV_OWNER' then return null; end if;
  l_out:='<nav class="af-mobile-nav" aria-label="Mobile navigation">';
  tab(1,'Home','fa-home',l_page=1);
  tab(2,'Modules','fa-th-large',l_page=2 or l_page between 1000 and 1999 or l_page>=20000);
  tab(8000,'Admin','fa-shield',l_page between 8000 and 8999);
  tab(9000,'More','fa-ellipsis-h',l_page=9000);
  return l_out||'</nav>';
end;"""
# Phase B: navigation progress bar and refresh skeletons on every page (presentation only; no data, no storage).
global_page.add(A.region_static("ui-behaviour","Interface behaviour",95,"""<div class="af-ui-progress" aria-hidden="true"></div>
<script>(function(){'use strict';if(window.AF_UI_READY)return;window.AF_UI_READY=true;var d=document,r=d.documentElement;
function busy(){r.classList.add('af-busy');}function idle(){r.classList.remove('af-busy');}
window.addEventListener('beforeunload',busy);window.addEventListener('pageshow',idle);
d.addEventListener('submit',busy,true);
function reg(e){var t=e.target;return t&&t.nodeType===1&&t.id?t:null;}
function bind(){if(window.apex&&apex.jQuery){apex.jQuery(d).on('apexbeforerefresh',function(e){var x=reg(e);if(x){x.classList.add('af-refreshing');x.setAttribute('aria-busy','true');}})
.on('apexafterrefresh',function(e){var x=reg(e);if(x){x.classList.remove('af-refreshing');x.removeAttribute('aria-busy');}});}}
if(d.readyState==='loading')d.addEventListener('DOMContentLoaded',bind);else bind();})();</script>""",
    template="@/blank-with-attributes-no-grid"))
global_page.add(A.region_plsql("mobile-nav","Mobile navigation",90,mobile_nav,
    css="af-mobile-nav-region"))
# Optional page-header extension slot (AFD_UI_EXT). The standard package body never enables it, so the region is not
# rendered: no markup and no space. The condition and the content are both decided on the server for each request.
_ext = A.region_plsql("page-header-ext", "Page header extension", 2, "return AFD_UI_EXT.header_html;")
_ext.add(A.cond_expr("AFD_UI_EXT.header_enabled"))
global_page.add(_ext)
A.write_page(global_page)
# Branded sign-in using native APEX authentication; no self-registration or OTP.
form=c("region","login-form",name="Sign in",type="staticContent")
form.add(g("layout",sequence=30,slot="subRegions",parentRegion="@form-panel"),
         g("appearance",template="@/blank-with-attributes",templateOptions="#DEFAULT#"))
members=[form,
 A.item("P9999_USERNAME","textField",10,"login-form","Development username",
        appearance={"template":"@/required-floating","templateOptions":"#DEFAULT#"},
        validation={"valueRequired":True,"maxLength":128},sessionState={"storage":"request"},
        advanced={"customAttributes":'autocomplete="username"'}),
 A.item("P9999_PASSWORD","password",20,"login-form","Password",
        appearance={"template":"@/required-floating","templateOptions":"#DEFAULT#"},
        validation={"valueRequired":True,"maxLength":128},sessionState={"storage":"request"},
        advanced={"customAttributes":'autocomplete="current-password"'}),
 A.button("login","LOGIN","Sign in",30,"login-form",hot=True,css="af-btn-block",static_id="af-login-btn"),
 A.process_code("login","Login",10,
 """begin
   if upper(trim(:P9999_USERNAME)) <> 'AFERP_DEV_OWNER' or :P9999_USERNAME is null then
     raise_application_error(-20001,'Sign in with the dedicated development account.');
   end if;
   apex_authentication.login(p_username=>upper(trim(:P9999_USERNAME)),p_password=>:P9999_PASSWORD);
 end;""",when_button="login")]
P.ASIDE = """<div class="af-auth-aside-inner">
  <div class="af-logo">{logo}</div>
  <h2>International ERP. <em>Development workspace.</em></h2>
  <p>Build and test persistent configuration in your hosted Oracle APEX workspace.</p>
  <ul class="af-auth-points"><li>57 configuration entry screens</li><li>Persistent native APEX master forms</li><li>Oracle APEX Accounts authentication</li><li>Isolated AFD_ objects; no commercial operations</li></ul>
  <div class="af-auth-foot">&copy; Al Fattah ERP · Development only</div>
</div>"""
A.write_page(P.auth_shell(9999,"Login","LOGIN","Sign in | Al Fattah ERP Development",
  "Welcome back","Private development. Sign in with your dedicated Oracle APEX account.",members))
def esc(s):return html.escape(str(s),quote=True)
def banner(title,desc,mode="PREVIEW ONLY",icon="fa-sliders",section=None):
    return A.region_static("head","Header",5,
      '<div class="af-page-head"><div class="af-page-head__icon"><span class="fa '+esc(icon)+'" aria-hidden="true"></span></div>'
      '<div class="af-page-head__text">'+('<nav class="af-crumbs" aria-label="Breadcrumb"><a href="f?p=&APP_ID.:1000:&SESSION.">Configuration</a><span aria-hidden="true"> / </span><span>'+esc(section)+'</span></nav>' if section else '')+'<h1>'+esc(title)+'</h1><p>'+esc(desc)+'</p></div></div>'
      '<div class="af-callout af-callout--info"><strong>Development · '+esc(mode)+'</strong> — Synthetic data only. No production or customer records.</div>',
      css="af-head-region")
def links(rows):
    out=['<div class="af-cfg-grid">']
    for page,title,desc,icon in rows:
        out.append('<a class="af-cfg-card" href="f?p=&APP_ID.:'+str(page)+':&SESSION."><span class="af-cfg-card__icon"><span class="fa '+esc(icon)+'" aria-hidden="true"></span></span><span class="af-cfg-card__body"><strong>'+esc(title)+'</strong><span>'+esc(desc)+'</span></span><span class="fa fa-angle-right af-cfg-card__go" aria-hidden="true"></span></a>')
    out.append("</div>")
    return "".join(out)
sections={k:(letter,title,icon,desc) for k,letter,title,icon,desc in C.SECTIONS}
# Preserve original ERP reservations. Uninstalled modules are not linked.
MODULES = [
 ("Configuration","Organization, master data, access and policies","fa-sliders",1000,1999,1000),
 ("Administration","Read-only administration design catalogue","fa-shield",8000,8999,8000),
 ("Sales","Customers, quotations, orders, deliveries, invoices and returns","fa-line-chart",20000,29999,20000),
 ("Purchase","Requisitions, sourcing, orders, receipts and supplier invoices","fa-shopping-cart",30000,39999,30000),
 ("Inventory","Items, warehouses, stock movements, counts and replenishment","fa-cubes",40000,49999,40000),
 ("Finance & Accounting","Ledgers and financial operations","fa-bank",50000,59999,None),
 ("Manufacturing","Production and planning","fa-industry",60000,69999,None),
 ("Quality Control","Inspection and quality management","fa-check-circle",70000,79999,None),
 ("Human Resources","People and workforce management","fa-users",80000,89999,None),
 ("CRM","Customer relationship management","fa-handshake-o",90000,99999,None),
 ("AI & Analytics","Assistant, reporting and analytics","fa-bar-chart",100000,109999,None),
]
def module_cards():
    cards=[]
    for title,desc,icon,lo,hi,target in MODULES:
        state="Development available" if target else "Not installed"
        link=('<a class="t-Button t-Button--hot" href="f?p=&APP_ID.:'+str(target)+':&SESSION.">Open '+esc(title)+'</a>') if target else ''
        cards.append('<article class="af-module-card"><span class="fa '+esc(icon)+' af-module-icon" aria-hidden="true"></span><span class="af-module-state">'+state+'</span><h2>'+esc(title)+'</h2><p>'+esc(desc)+'</p><span class="af-module-range">Reserved pages: '+str(lo)+'–'+str(hi)+'</span>'+link+'</article>')
    return '<div class="af-module-grid">'+''.join(cards)+'</div>'

# Source-derived business-field preview without sensitive fields or table reads.
def field_cards(fields, title):
    if not fields: return ""
    return '<h2 class="af-section-title">'+esc(title)+'</h2><p class="af-muted">Source-defined field design; no live values or controls are connected here.</p><div class="af-field-grid">'+''.join(
      '<article class="af-field-card"><h3>'+esc(label)+'</h3><span class="af-field-meta">'+esc(kind)+'</span><p>'+esc(requirement)+'</p></article>'
      for label,kind,requirement in fields)+'</div>'
def safe_label(n):
    return not re.search(r"password|secret|token|account_no|account_number|private_key|credential|api_key|iban|routing_number",n,re.I)
def field_preview(src, pid, opts):
    out=[]
    for entity in [src,opts.get("secondary")]:
        if entity not in C.E: continue
        e=C.E[entity]; fields=[]
        for col in e.cols:
            if col.sensitive or col.ui in ("none","hidden") or not col.form or not safe_label(col.name):continue
            kind=col.ui if col.ui!="auto" else ("select" if col.lov or col.values or col.lov_sql else "number" if col.base_type=="NUMBER" else "date" if col.base_type in ("DATE","TIMESTAMP") else "text")
            kind={"select":"Select list","number":"Number","date":"Date","text":"Text","textarea":"Long text","switch":"Switch","email":"Email","url":"URL","file":"File","display":"Display only"}.get(kind,kind.title())
            note="Read only" if col.readonly or col.ui=="display" else "Required" if col.req else "Optional"
            if col.values: note+=" · "+", ".join(str(v) for v in col.values)
            if col.cascade_parent: note+=" · Dependent selection"
            fields.append((col.label_text,kind,note))
        out.append(field_cards(fields,e.label+" field design"))
    if out: return "".join(out)
    if src in C.REPORT_COLS:
        fields=[(o.get("heading",n.replace("_"," ").title()),"Report column","Read only") for n,o in C.REPORT_COLS[src] if o.get("type")!="hidden" and safe_label(n)]
        return field_cards(fields,"Original report columns")
    fields=[]; seen=set()
    for original_id in range(pid,pid+10):
        for f in sorted((ROOT/"apex/aferp-configuration/pages").glob("p%05d-*.apx"%original_id)):
            raw=f.read_text()
            for m in re.finditer(r"(?ms)^    pageItem (\S+) \(\n(.*?)(?=^    \)|\Z)",raw):
                name,body=m.groups()
                t=re.search(r"(?m)^        type: ([^\n]+)",body)
                l=re.search(r"(?m)^            label: ([^\n]+)",body)
                if not t or not l or t.group(1) in ("hidden","password") or not safe_label(name):continue
                label=l.group(1).strip().strip('"')
                if not safe_label(label) or label in seen:continue
                seen.add(label)
                required="Required" if "valueRequired: true" in body else "Optional / display"
                fields.append((label,t.group(1),required))
    return field_cards(fields,"Original screen fields")
def page(pid,title,desc,members,mode="DEFERRED",group="configuration",icon="fa-sliders",section=None):
    p=A.app_page(pid,title,"EVAL-"+str(pid),title,"AUTHENTICATED",group=group,members=[banner(title,desc,mode,icon,section),*members])
    A.write_page(p)
nav=c("list","navigation-menu",name="Navigation Menu")
nav.add(A.entry("home","Home",10,page=1,icon="fa-home"),A.entry("modules","Modules",15,page=2,icon="fa-th-large"),A.entry("configuration","Configuration",20,page=1000,icon="fa-sliders"))
page(2,"Modules","A single workspace for current and future ERP modules.",[A.region_static("module-directory","Module directory",10,module_cards())],group="workspace",icon="fa-th-large")
# Page 1 is unchanged by module installs (modules are reached from page 2 and the navigation menu).
home=links([(2,"All modules","Open the module directory and see available or planned modules.","fa-th-large"),(1000,"Configuration","57 Configuration screens; persistent master forms and clearly marked deferred operations.","fa-sliders"),(8000,"Administration preview","21 read-only design previews; no live controls.","fa-shield"),(9000,"App settings","Appearance, installation and account.","fa-cog")])
page(1,"Al Fattah ERP","Private hosted development",[A.region_static("overview","Overview",10,
  '<div class="af-kpis"><div class="af-kpi"><div><span class="af-kpi__label">Configuration screens</span><strong class="af-kpi__value">57</strong></div></div><div class="af-kpi"><div><span class="af-kpi__label">Persistent master tables</span><strong class="af-kpi__value">'+str(len(DEV.SPECS))+'</strong></div></div><div class="af-kpi"><div><span class="af-kpi__label">Native authentication</span><strong class="af-kpi__value">APEX</strong></div></div></div>'+home)],group="workspace")
page(1000,"Configuration","Explore the ten Phase 01 configuration areas.",[A.region_static("sections","Sections",10,links([(1000+10*next(s[0] for s in C.SCREENS if s[1]==k),title,desc,icon) for k,letter,title,icon,desc in C.SECTIONS]))])
for i,(k,letter,title,icon,desc) in enumerate(C.SECTIONS):
    sub=[s for s in C.SCREENS if s[1]==k]
    parent="section-"+k
    nav.add(A.entry(parent,title,30+i*10,page=1000+10*sub[0][0],parent="configuration",icon=icon))
    for n,sec,st,kind,src,res,sd,opts in sub:
        pid=1000+n*10
        nav.add(A.entry("screen-"+str(n),st,n*10,page=pid,parent=parent))
        body=[]
        if n in DEV.SPECS: continue
        body.append(A.region_static("preview","Feature preview",10,
          "<div class='af-card'><h2>Not enabled in Development Edition</h2><p>"+esc(sd)+"</p><p>Enterprise-specific operations are retained in the separate Enterprise branch. No action is available on this screen.</p></div>"))
        design=field_preview(src,pid,opts)
        if design:body.append(A.region_static("field-design","Field design",70,design))
        body.append(A.region_static("section-links","Related screens",90,'<details class="af-related"><summary>Related '+esc(title)+' screens</summary>'+links([(1000+10*x[0],x[2],x[6],icon) for x in sub if x[0]!=n])+'</details>'))
        page(pid,st,sd,body,"DEFERRED",icon=icon,section=title)
nav.add(A.entry("platform","Admin preview",300,page=8000,icon="fa-shield"))
page(8000,"Platform Administration","Read-only design catalogue; not actual platform privileges.",[A.region_static("admin-catalogue","Admin features",10,links([(pid,title,desc,"fa-shield") for pid,title,t,cols,desc in PL.REPORTS]))],group="platform")
for pid,title,table,cols,desc in PL.REPORTS:
    nav.add(A.entry("admin-"+str(pid),title,pid,page=pid,parent="platform"))
    page(pid,title,desc,[A.region_static("admin-preview","Preview",10,
      "<div class='af-card'><h2>Production operation unavailable</h2><p>"+esc(desc)+"</p><p>No platform queries, admin grants, email, payment, scheduled tasks or deletion operations run in this version.</p></div><h2>Report columns in full ERP</h2><div class='af-cfg-grid'>"+ "".join("<div class='af-card'>"+esc(x.replace("_"," ").title())+"</div>" for x in cols.split())+"</div>")],group="platform")
nav.add(A.entry("mobile-more","App settings",400,page=9000,icon="fa-cog"))
page(9000,"App settings","Make the development workspace comfortable on your device.",[
  A.region_static("device-settings","Device settings",10,
  """<div class="af-mobile-settings">
   <section class="af-card"><h2>Install Al Fattah</h2><p>Open from your phone home screen. An internet connection is required.</p><a class="t-Button t-Button--hot a-pwaInstall af-touch" href="#action$a-pwa-install"><span class="fa fa-download" aria-hidden="true"></span> Install app</a><p id="af-install-state" role="status">Installation depends on your browser.</p></section>
   <section class="af-card"><h2>Appearance</h2><div class="af-theme-options"><button type="button" class="t-Button af-touch" data-af-theme-choice="LIGHT">Light</button><button type="button" class="t-Button af-touch" data-af-theme-choice="DARK">Dark</button><button type="button" class="t-Button af-touch" data-af-theme-choice="SYSTEM">System</button></div></section>
   <section class="af-card"><h2>Connection</h2><p id="af-network-state" role="status">Checking connection...</p><p>Record editing needs a connected APEX session. No offline transactions, sync or push notifications are enabled.</p></section>
   <section class="af-card"><h2>Account</h2><p>Private development account. Do not enter customer information.</p><a class="t-Button af-touch" href="&LOGOUT_URL.">Sign out</a></section>
  </div>""")
],mode="DEVICE SETTINGS",group="workspace")
# Replace the selected preview screens with native persistent report/modal pages.
entities=DEV.prepare(A,X,C)
DEV.pages(A,X,C,entities,banner)
for n in (95,100,101,102,103):
    pid=DEV.page_id(n)
    nav.add(A.entry("reference-"+str(n),entities[n].plural,700+n,page=pid,parent="section-ref"))
# Purchase Management (30000-30299): database-backed pages over the AFD_PUR objects.
pur_pages,pur_nav=PUR.build(A,X)
nav.add(A.entry("purchase","Purchase",250,page=30000,icon="fa-shopping-cart"))
for ident,label,seq,pid,parent,icon in pur_nav:
    nav.add(A.entry(ident,label,seq,page=pid,parent=parent,icon=icon))
# Inventory & Warehouse Management (40000-40999): database-backed pages over the AFD_INV objects.
inv_pages,inv_nav=INV.build(A,X)
nav.add(A.entry("inventory","Inventory",260,page=40000,icon="fa-cubes"))
for ident,label,seq,pid,parent,icon in inv_nav:
    nav.add(A.entry(ident,label,seq,page=pid,parent=parent,icon=icon))
# Sales & Distribution Management (20000-20999): database-backed pages over the AFD_SAL objects.
sal_pages,sal_nav=SAL.build(A,X)
nav.add(A.entry("sales","Sales",240,page=20000,icon="fa-line-chart"))
for ident,label,seq,pid,parent,icon in sal_nav:
    nav.add(A.entry(ident,label,seq,page=pid,parent=parent,icon=icon))
# Finance & Accounting (50000-50999): database-backed pages over the AFD_FIN objects.
fin_pages,fin_nav=FIN.build(A,X)
nav.add(A.entry("finance","Finance",270,page=50000,icon="fa-university"))
for ident,label,seq,pid,parent,icon in fin_nav:
    nav.add(A.entry(ident,label,seq,page=pid,parent=parent,icon=icon))
# Business Intelligence (60000-60999): read-only dashboards over the AFD_BI package.
bi_pages,bi_nav=BI.build(A,X)
nav.add(A.entry("analytics","Analytics",280,page=60000,icon="fa-bar-chart"))
for ident,label,seq,pid,parent,icon in bi_nav:
    nav.add(A.entry(ident,label,seq,page=pid,parent=parent,icon=icon))
# Help Centre and the deterministic assistant (70000-70999): read-only pages over the AFD_ASSIST package.
help_pages,help_nav=HELP.build(A,X)
nav.add(A.entry("help","Help",290,page=70000,icon="fa-question-circle"))
for ident,label,seq,pid,parent,icon in help_nav:
    nav.add(A.entry(ident,label,seq,page=pid,parent=parent,icon=icon))
# Module stylesheet: css/ copies for the Purchase pages' page-level links, root-level copies for the
# application-level link (the hosted application keeps the root-level files).
sf=A.APP/"shared-components"/"static-files.apx"
for d in ("css/",""):
    for n in ["aferp-modules.css","aferp-modules.min.css"]:
        (A.APP/"shared-components"/"static-files"/(d+n)).write_text((ROOT/"src/ui/css"/n).read_text())
        sf.write_text(sf.read_text().rstrip()+"\n\nfile "+d+n+" (\n    mimeType: text/css\n    charSet: utf-8\n)\n")
# All main and related screens are directly reachable from the overview, not just section-first links.
dashboard_rows=[]
for k,letter,title,icon,desc in C.SECTIONS:
    rows=[(1000+10*x[0],x[2],x[6],icon) for x in C.SCREENS if x[1]==k]
    if k=="ref":
        rows += [(DEV.page_id(n),entities[n].plural,"Persistent reference or related master",icon) for n in (95,100,101,102,103)]
    dashboard_rows.append('<section class="af-config-section"><h2>'+esc(title)+'</h2>'+links(rows)+'</section>')
page(1000,"Configuration","Persistent masters and clearly marked future operations.",
     [A.region_static("sections","Sections",10,"".join(dashboard_rows))],mode="DEVELOPMENT")
# Phase B navigation: functional groups, breadcrumbs for full pages without one, current entry on detail pages.
import ui_nav
ui_nav.regroup(nav)
ui_nav.add_crumbs(nav,A.APP,esc)
ui_nav.mark_current(nav,A.APP)
A.write("shared-components/lists/navigation-menu.apx",A.render(nav))
bar=c("list","navigation-bar",name="Navigation Bar")
bar.add(A.entry("eval","Development only",10,page=1,icon="fa-flask"),
        A.entry("theme-light","Light theme",20,url="javascript:AF.applyTheme('LIGHT');",icon="fa-sun-o"),
        A.entry("theme-dark","Dark theme",30,url="javascript:AF.applyTheme('DARK');",icon="fa-moon-o"),
        A.entry("theme-system","System theme",40,url="javascript:AF.applyTheme('SYSTEM');",icon="fa-desktop"),
        A.entry("page-help","Help for this page",45,url="f?p=&APP_ID.:70002:&SESSION.::&DEBUG.::P70002_PAGE:&APP_PAGE_ID.",icon="fa-question-circle-o",cond=g("serverSideCondition",type="userIsAuthenticated")),
        A.entry("logout","Sign out",50,url="&LOGOUT_URL.",icon="fa-sign-out",cond=g("serverSideCondition",type="userIsAuthenticated")))
A.write("shared-components/lists/navigation-bar.apx",A.render(bar))
# Never permit original runtime packages or external execution in this edition.
pages=list((A.APP/"pages").glob("*.apx"))
assert len(pages)==84+5+sum(n not in DEV.READONLY for n in DEV.SPECS)+len(pur_pages)+len(inv_pages)+len(sal_pages)+len(fin_pages)+len(bi_pages)+len(help_pages),len(pages)
assert len({int(p.name.split("-")[0][1:]) for p in pages})==len(pages)
for path in A.APP.rglob("*.apx"):
    raw=path.read_text()
    if re.search(r"\b(?:saas_|cfg_|dbms_crypto|apex_mail|apex_web_service|utl_http|dbms_scheduler)\w*",raw,re.I):
        raise SystemExit("Disallowed Enterprise backend reference: "+str(path))
    if "authentication: public" in raw and not path.name.startswith("p09999"):
        raise SystemExit("Unexpected public page: "+str(path))
out=pathlib.Path(sys.argv[1]).resolve()
out.mkdir(parents=True,exist_ok=True)
seed_counts=DEV.write_sql(ROOT,out,entities)
with zipfile.ZipFile(out/"AL_FATTAH_ERP_FREE_DEVELOPMENT.zip","w",zipfile.ZIP_DEFLATED) as z:
    for f in sorted(A.APP.rglob("*")):
        if f.is_file():z.write(f,f.relative_to(A.APP).as_posix())
(out/"MANIFEST.json").write_text(json.dumps({"status":"DEVELOPMENT_QA_ONLY","application_id_suggested":260301,
 "pages":len(pages),"configuration_entries":57,"persistent_master_tables":len(entities),
 "editable_master_forms":sum(n not in DEV.READONLY for n in DEV.SPECS),
 "persistent_pages":[DEV.page_id(n) for n in DEV.SPECS],"reference_seed_counts":seed_counts,
 "schema":"WKSP_LABAIK","object_prefix":"AFD_","owner":DEV.OWNER,
 "enterprise_crypto_retained_in":"review/phase01-release-gates",
 "enterprise_checkpoint":"f3cc6c09b41ea951fac2d165f0ae4922596db57e",
 "commercial_execution":False,"pwa_enabled":True,"offline_transactions":False},indent=2))
print("Free development generated",len(pages),"pages,",len(entities),"persistent tables")
