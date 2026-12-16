#!/usr/bin/env python3
"""Standalone owner-only hosted evaluation. No schema DDL, no production package calls."""
import pathlib, sys, html, re, json, zipfile, shutil
ROOT=pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"tools"/"afgen"))
import apexgen as A
import apex_pages_config as C
import apex_pages_public as P
import apex_pages_platform as PL
import apex_crud as X
from apxw import c,g
A.ROOT=ROOT
A.APP=ROOT/"apex"/"aferp-labaik-evaluation"
A.DEFAULT_APP_ID=260201
A.APP_ALIAS="AL-FATTAH-EVAL"
A.APP_NAME="Al Fattah ERP — Evaluation"
if A.APP.exists():
    shutil.rmtree(A.APP)
A.REGISTRY.clear()
A.scaffold()
# Preserve the branded theme and security defaults. No custom SaaS lifecycle hooks.
app=A.application()
drop={"databaseSession","authentication","authorization","errorHandling","progressiveWebApp","javaScript"}
app.members=[m for m in app.members if getattr(m,"name",None) not in drop]
app.props["version"]="Hosted evaluation 1.1 - Mobile PWA"
app.add(g("authentication",scheme="@evaluation-accounts"),
        g("authorization",scheme="@evaluation-owner",runOnPublicPages=False),
        g("javaScript",fileUrls="#APP_FILES#js/aferp#MIN#.js?v=eval2"),
        g("progressiveWebApp",enable=True,appShortName="Al Fattah",installable=True,display="standalone",themeColor="#101B2D",backgroundColor="#F4F7FA"))
A.write("application.apx",A.render(app))
auth=c("authentication","evaluation-accounts",name="Oracle APEX Accounts (Evaluation)",type="oracleApexAccounts")
auth.add(g("sessionSharing",type="app"),g("sessionNotValid",redirectTo="loginPage"),
         g("postLogout",redirectTo="url",url="f?p=&APP_ID.:LOGIN:0"))
A.write("shared-components/authentications.apx",A.render(auth))
guard=c("authorization","evaluation-owner",name="Evaluation Owner Only",type="plSqlFunctionBody")
guard.add(g("settings",plsqlFunctionBody=A.plsql("return apex_authentication.is_authenticated and upper(:APP_USER) = 'AFERP_EVAL_OWNER';")),
          g("error",errorMessage="Only the dedicated evaluation account may use this application."),
          g("advanced",evaluationType="perPageView"))
A.write("shared-components/authorizations.apx",A.render(guard))
A.write("shared-components/themes/universal-theme/theme.apx",A.theme())
A.write("shared-components/static-files.apx",A.static_files())
# Isolate theme preference from existing ERP and eliminate original AJAX/crypto hooks.
js="""(function(){'use strict';var k='af-eval-theme',r=document.documentElement,m=window.matchMedia('(prefers-color-scheme: dark)');window.AF={applyTheme:function(x){x=['LIGHT','DARK','SYSTEM'].includes(x)?x:'SYSTEM';r.dataset.afTheme=x;r.classList.toggle('af-dark',x==='DARK'||(x==='SYSTEM'&&m.matches));try{localStorage.setItem(k,x)}catch(e){}}};var x='SYSTEM';try{x=localStorage.getItem(k)||x}catch(e){}AF.applyTheme(x);m.addEventListener('change',function(){AF.applyTheme(r.dataset.afTheme)});})();"""
for n in ["aferp.js","aferp.min.js"]:
    (A.APP/"shared-components"/"static-files"/"js"/n).write_text(js+"\n"+(ROOT/"src/ui/js/labaik-pwa.js").read_text())
for n in ["aferp.css","aferp.min.css"]:
    f=A.APP/"shared-components"/"static-files"/"css"/n
    f.write_text(f.read_text()+"\n"+(ROOT/"src/ui/css/labaik-pwa.css").read_text())
# Global page is intentionally empty, no SaaS database session processes.
global_page=c("page",0,name="Global Page")
global_page.add(A.region_static("eval-ribbon","Evaluation environment",1,
  '<div class="af-env-ribbon" role="note">LABAIK evaluation · Synthetic session samples only · No live ERP operations</div>'))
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
  if not apex_authentication.is_authenticated or upper(:APP_USER)<>'AFERP_EVAL_OWNER' then return null; end if;
  l_out:='<nav class="af-mobile-nav" aria-label="Mobile navigation">';
  tab(1,'Home','fa-home',l_page=1);
  tab(1000,'Setup','fa-sliders',l_page between 1000 and 1570);
  tab(8000,'Admin','fa-shield',l_page between 8000 and 8200);
  tab(9000,'More','fa-ellipsis-h',l_page=9000);
  return l_out||'</nav>';
end;"""
global_page.add(A.region_plsql("mobile-nav","Mobile navigation",90,mobile_nav,
    css="af-mobile-nav-region"))
A.write_page(global_page)
# Branded sign-in using native APEX authentication; no self-registration or OTP.
form=c("region","login-form",name="Sign in",type="staticContent")
form.add(g("layout",sequence=30,slot="subRegions",parentRegion="@form-panel"),
         g("appearance",template="@/blank-with-attributes",templateOptions="#DEFAULT#"))
members=[form,
 A.item("P9999_USERNAME","textField",10,"login-form","Evaluation username",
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
   if upper(trim(:P9999_USERNAME)) <> 'AFERP_EVAL_OWNER' or :P9999_USERNAME is null then
     raise_application_error(-20001,'Sign in with the dedicated evaluation account.');
   end if;
   apex_authentication.login(p_username=>upper(trim(:P9999_USERNAME)),p_password=>:P9999_PASSWORD);
 end;""",when_button="login")]
P.ASIDE = """<div class="af-auth-aside-inner">
  <div class="af-logo">{logo}</div>
  <h2>International ERP. <em>Private evaluation.</em></h2>
  <p>Explore the original Al Fattah design in your hosted Oracle APEX workspace.</p>
  <ul class="af-auth-points"><li>57 configuration screen previews</li><li>Session-only synthetic sample forms</li><li>Oracle APEX Accounts authentication</li><li>No existing ERP records or live commercial operations</li></ul>
  <div class="af-auth-foot">&copy; Al Fattah ERP · Evaluation only</div>
</div>"""
A.write_page(P.auth_shell(9999,"Login","LOGIN","Sign in | Al Fattah ERP Evaluation",
  "Welcome back","Private evaluation only. Sign in with your dedicated Oracle APEX account.",members))
def esc(s):return html.escape(str(s),quote=True)
def banner(title,desc,mode="PREVIEW ONLY"):
    return A.region_static("head","Header",5,
      '<div class="af-page-head"><div class="af-page-head__icon"><span class="fa fa-sliders" aria-hidden="true"></span></div>'
      '<div class="af-page-head__text"><h1>'+esc(title)+'</h1><p>'+esc(desc)+'</p></div></div>'
      '<div class="af-callout af-callout--info"><strong>Evaluation only · '+esc(mode)+'</strong> — Synthetic data only. No live ERP database or customer records.</div>',
      css="af-head-region")
def links(rows):
    out=['<div class="af-cfg-grid">']
    for page,title,desc,icon in rows:
        out.append('<a class="af-cfg-card" href="f?p=&APP_ID.:'+str(page)+':&SESSION."><span class="af-cfg-card__icon"><span class="fa '+esc(icon)+'" aria-hidden="true"></span></span><span class="af-cfg-card__body"><strong>'+esc(title)+'</strong><span>'+esc(desc)+'</span></span><span class="fa fa-angle-right af-cfg-card__go" aria-hidden="true"></span></a>')
    out.append("</div>")
    return "".join(out)
sections={k:(letter,title,icon,desc) for k,letter,title,icon,desc in C.SECTIONS}
# Session-only sample forms for safe non-sensitive master data. Not business logic.
editable={
  1:("Organization code","Organization name"),
  2:("Company code","Legal entity name"),
  3:("Branch code","Branch name"),
  4:("Department code","Department name"),
  5:("Business unit code","Business unit name"),
  7:("Subdivision code","Subdivision name"),
  8:("City code","City name"),
  9:("Region code","Region name"),
  10:("Currency code","Currency name"),
  12:("Unit code","Unit name"),
  25:("Financial year code","Financial year label"),
  26:("Period code","Accounting period label"),
  27:("Tax code","Tax label"),
  33:("Document code","Numbering label"),
  34:("Locale code","Regional preference label"),
}
def sandbox(no,pid,title,labels):
    col="AF_EVAL_"+str(pid)
    pfx="P"+str(pid)
    code,name=labels
    seed=f"""begin
      if not apex_collection.collection_exists('{col}') then
        apex_collection.create_collection('{col}');
        apex_collection.add_member(p_collection_name=>'{col}',p_c001=>'DEMO-001',p_c002=>'Sample {title.replace("'","''")}',p_c003=>'ACTIVE');
      end if;
    end;"""
    out=[A.process_code("seed-sample","Initialize session sample",10,seed,point="beforeHeader")]
    out.append(X.ir_region("sample-report","Session sample records",10,
      f"select seq_id, c001 sample_code, c002 sample_name, c003 status from apex_collections where collection_name='{col}'",
      [("seq_id",{"dt":"number","type":"hidden"}),("sample_code",{"heading":code}),("sample_name",{"heading":name}),("status",{})],
      "seq_id",export=False,page_id=pid,no_data="No sample records. Add a synthetic entry below."))
    out.append(A.region_static("sample-editor","Sample editor",20,
      "<h2 class='af-section-title'>Session-only sample editor</h2><p>Use fictional codes and labels. This demonstrates the form and report, not the original ERP business rules. Up to 20 records per session.</p>",template="@/standard",css="af-form-card"))
    out += [P.select(pfx+"_ROW",10,"sample-editor","Existing sample (for update or remove)",required=False,
              lov_sql=f"select c001||' / '||c002 d,seq_id r from apex_collections where collection_name='{col}' order by seq_id"),
            P.text(pfx+"_CODE",20,"sample-editor",code,required=False,maxlen=30),
            P.text(pfx+"_NAME",30,"sample-editor",name,required=False,maxlen=100),
            P.select(pfx+"_STATUS",40,"sample-editor","Status",required=False,static="STATIC2:Active;ACTIVE,Inactive;INACTIVE"),
            A.button("add-sample","ADD_SAMPLE","Add sample",50,"sample-editor",hot=True,validate=False),
            A.button("update-sample","UPDATE_SAMPLE","Update selected",60,"sample-editor",validate=False),
            A.button("remove-sample","REMOVE_SAMPLE","Remove selected",70,"sample-editor",validate=False,confirm="Remove only this session sample?")]
    common=f"""declare
      l_code varchar2(30):=upper(trim(:{pfx}_CODE));
      l_name varchar2(100):=trim(:{pfx}_NAME);
      l_status varchar2(10):=nvl(:{pfx}_STATUS,'ACTIVE');
      l_count number;
      l_seq number;
    begin
      if not apex_authentication.is_authenticated or upper(:APP_USER)<>'AFERP_EVAL_OWNER' then raise_application_error(-20001,'Access denied.'); end if;
      if not apex_collection.collection_exists('{col}') then raise_application_error(-20001,'Sample session expired. Reload the page.'); end if;
    """
    validate="""if l_code is null or not regexp_like(l_code,'^[A-Z0-9_-]{1,30}$') or l_name is null or length(l_name)>100 or l_status not in ('ACTIVE','INACTIVE') then raise_application_error(-20001,'Enter a synthetic code and label and valid status.'); end if;"""
    selected=f"""if :{pfx}_ROW is null or not regexp_like(:{pfx}_ROW,'^[0-9]+$') then raise_application_error(-20001,'Select a sample row.'); end if;
      l_seq:=to_number(:{pfx}_ROW);
      select count(*) into l_count from apex_collections where collection_name='{col}' and seq_id=l_seq;
      if l_count<>1 then raise_application_error(-20001,'Sample row no longer exists.'); end if;"""
    clear=f":{pfx}_ROW:=null; :{pfx}_CODE:=null; :{pfx}_NAME:=null; :{pfx}_STATUS:=null;"
    for ident,body in [
      ("add-sample",validate+f"""
      if apex_collection.collection_member_count('{col}')>=20 then raise_application_error(-20001,'Sample limit reached.'); end if;
      select count(*) into l_count from apex_collections where collection_name='{col}' and c001=l_code;
      if l_count<>0 then raise_application_error(-20001,'Sample code already exists.'); end if;
      apex_collection.add_member(p_collection_name=>'{col}',p_c001=>l_code,p_c002=>l_name,p_c003=>l_status);"""),
      ("update-sample",selected+validate+f"""
      select count(*) into l_count from apex_collections where collection_name='{col}' and c001=l_code and seq_id<>l_seq;
      if l_count<>0 then raise_application_error(-20001,'Sample code already exists.'); end if;
      apex_collection.update_member(p_collection_name=>'{col}',p_seq=>l_seq,p_c001=>l_code,p_c002=>l_name,p_c003=>l_status);"""),
      ("remove-sample",selected+f"apex_collection.delete_member(p_collection_name=>'{col}',p_seq=>l_seq);")]:
        out.append(A.process_code(ident,ident.replace("-"," ").title(),30,common+body+clear+" end;",when_button=ident,success="Session sample updated."))
    return out
# Source-derived business-field preview without sensitive fields or table reads.
def field_preview(src):
    if not src or src not in C.E:return ""
    e=C.E[src]
    labels=[]
    for col in e.cols:
        if getattr(col,"sensitive",False) or getattr(col,"ui",None) in ("none","hidden") or not getattr(col,"form",True):continue
        n=getattr(col,"name","")
        if re.search(r"password|secret|token|account_no|private_key|credential",n,re.I):continue
        labels.append(n.replace("_"," ").title())
    if not labels:return ""
    return "<h2 class='af-section-title'>Original configuration fields</h2><div class='af-cfg-grid'>"+ "".join("<div class='af-card'><strong>"+esc(x)+"</strong><p class='af-muted'>Field preview</p></div>" for x in labels[:24])+"</div>"
def page(pid,title,desc,members,mode="PREVIEW ONLY",group="configuration"):
    p=A.app_page(pid,title,"EVAL-"+str(pid),title,"AUTHENTICATED",group=group,members=[banner(title,desc,mode),*members])
    A.write_page(p)
nav=c("list","navigation-menu",name="Navigation Menu")
nav.add(A.entry("home","Home",10,page=1,icon="fa-home"),A.entry("configuration","Configuration",20,page=1000,icon="fa-sliders"))
home=links([(1000,"Configuration","57 source-derived screen previews and selected session-only forms.","fa-sliders"),(8000,"Administration preview","21 read-only design previews; no live controls.","fa-shield")])
page(1,"Al Fattah ERP","Private hosted evaluation",[A.region_static("overview","Overview",10,
  '<div class="af-kpis"><div class="af-kpi"><div><span class="af-kpi__label">Configuration screens</span><strong class="af-kpi__value">57</strong></div></div><div class="af-kpi"><div><span class="af-kpi__label">Sample editors</span><strong class="af-kpi__value">'+str(len(editable))+'</strong></div></div><div class="af-kpi"><div><span class="af-kpi__label">Schema tables created</span><strong class="af-kpi__value">0</strong></div></div></div>'+home)],group="workspace")
page(1000,"Configuration","Explore the ten Phase 01 configuration areas.",[A.region_static("sections","Sections",10,links([(1000+10*next(s[0] for s in C.SCREENS if s[1]==k),title,desc,icon) for k,letter,title,icon,desc in C.SECTIONS]))])
for i,(k,letter,title,icon,desc) in enumerate(C.SECTIONS):
    sub=[s for s in C.SCREENS if s[1]==k]
    parent="section-"+k
    nav.add(A.entry(parent,title,30+i*10,page=1000+10*sub[0][0],parent="configuration",icon=icon))
    for n,sec,st,kind,src,res,sd,opts in sub:
        pid=1000+n*10
        nav.add(A.entry("screen-"+str(n),st,n*10,page=pid,parent=parent))
        body=[A.region_static("section-links","Related screens",8,links([(1000+10*x[0],x[2],x[6],icon) for x in sub if x[0]!=n]))]
        if n in editable:body+=sandbox(n,pid,st,editable[n])
        else:body.append(A.region_static("preview","Feature preview",10,
          "<div class='af-card'><h2>Not connected in hosted evaluation</h2><p>"+esc(sd)+"</p><p>Original business logic, live data, and protected operations are retained in the full ERP source. No live action is available here.</p></div>"+field_preview(src)))
        page(pid,st,sd,body,"SESSION SAMPLE" if n in editable else "PREVIEW ONLY")
nav.add(A.entry("platform","Admin preview",300,page=8000,icon="fa-shield"))
page(8000,"Platform Administration","Read-only design catalogue; not actual platform privileges.",[A.region_static("admin-catalogue","Admin features",10,links([(pid,title,desc,"fa-shield") for pid,title,t,cols,desc in PL.REPORTS]))],group="platform")
for pid,title,table,cols,desc in PL.REPORTS:
    nav.add(A.entry("admin-"+str(pid),title,pid,page=pid,parent="platform"))
    page(pid,title,desc,[A.region_static("admin-preview","Preview",10,
      "<div class='af-card'><h2>Production operation unavailable</h2><p>"+esc(desc)+"</p><p>No platform queries, admin grants, email, payment, scheduled tasks or deletion operations run in this version.</p></div><h2>Report columns in full ERP</h2><div class='af-cfg-grid'>"+ "".join("<div class='af-card'>"+esc(x.replace("_"," ").title())+"</div>" for x in cols.split())+"</div>")],group="platform")
nav.add(A.entry("mobile-more","App settings",400,page=9000,icon="fa-cog"))
page(9000,"App settings","Make the evaluation comfortable on your device.",[
  A.region_static("device-settings","Device settings",10,
  """<div class="af-mobile-settings">
   <section class="af-card"><h2>Install Al Fattah</h2><p>Open from your phone home screen. An internet connection is required.</p><a class="t-Button t-Button--hot a-pwaInstall af-touch" href="#action$a-pwa-install"><span class="fa fa-download" aria-hidden="true"></span> Install app</a><p id="af-install-state" role="status">Installation depends on your browser.</p></section>
   <section class="af-card"><h2>Appearance</h2><div class="af-theme-options"><button type="button" class="t-Button af-touch" data-af-theme-choice="LIGHT">Light</button><button type="button" class="t-Button af-touch" data-af-theme-choice="DARK">Dark</button><button type="button" class="t-Button af-touch" data-af-theme-choice="SYSTEM">System</button></div></section>
   <section class="af-card"><h2>Connection</h2><p id="af-network-state" role="status">Checking connection...</p><p>Sample editing needs a connected APEX session. No offline transactions, sync or push notifications are enabled.</p></section>
   <section class="af-card"><h2>Account</h2><p>Private evaluation account. Do not enter customer information.</p><a class="t-Button af-touch" href="&LOGOUT_URL.">Sign out</a></section>
  </div>""")
],group="workspace")
A.write("shared-components/lists/navigation-menu.apx",A.render(nav))
bar=c("list","navigation-bar",name="Navigation Bar")
bar.add(A.entry("eval","Evaluation only",10,page=1,icon="fa-flask"),
        A.entry("theme-light","Light theme",20,url="javascript:AF.applyTheme('LIGHT');",icon="fa-sun-o"),
        A.entry("theme-dark","Dark theme",30,url="javascript:AF.applyTheme('DARK');",icon="fa-moon-o"),
        A.entry("theme-system","System theme",40,url="javascript:AF.applyTheme('SYSTEM');",icon="fa-desktop"),
        A.entry("logout","Sign out",50,url="&LOGOUT_URL.",icon="fa-sign-out",cond=g("serverSideCondition",type="userIsAuthenticated")))
A.write("shared-components/lists/navigation-bar.apx",A.render(bar))
# Invariants: no original schema refs, remote actions, auth bypass or public business pages.
pages=list((A.APP/"pages").glob("*.apx"))
assert len(pages)==83, len(pages) # existing 82 plus device settings
for path in A.APP.rglob("*.apx"):
    s=path.read_text()
    if re.search(r"\b(?:saas_|cfg_|dbms_crypto|apex_mail|apex_web_service|utl_http|dbms_scheduler)\w*",s,re.I):
        raise SystemExit("Disallowed backend reference: "+str(path))
    if "authentication: public" in s and not path.name.startswith("p09999"):
        raise SystemExit("Unexpected public page: "+str(path))
out=pathlib.Path(sys.argv[1]).resolve()
out.mkdir(parents=True,exist_ok=True)
with zipfile.ZipFile(out/"AL_FATTAH_ERP_LABAIK_EVALUATION.zip","w",zipfile.ZIP_DEFLATED) as z:
    for f in sorted(A.APP.rglob("*")):
        if f.is_file():z.write(f,f.relative_to(A.APP).as_posix())
(out/"MANIFEST.json").write_text(json.dumps({"status":"EVALUATION_ONLY","application_id_suggested":260201,"pages":len(pages),"configuration_previews":57,"session_sample_editors":len(editable),"admin_previews":21,"schema_ddl":0,"live_backend":False,"pwa_enabled":True,"installable":True,"offline_transactions":False,"account":"AFERP_EVAL_OWNER"},indent=2))
print("Hosted evaluation generated:",len(pages),"pages,",len(editable),"sample editors, zero schema DDL")
