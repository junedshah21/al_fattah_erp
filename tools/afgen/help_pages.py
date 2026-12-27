"""Help Centre and deterministic ERP Assistant pages 70000-70999 of Application 165858 (ERP-DEV-2.0, phase H).

Content and answers come from the read-only AFD_ASSIST package (src/database/assistant). The assistant is
deterministic: it answers from help articles, defined figures (AFD_BI) and read-only reports (AFD_AI_TOOLS) of the
companies the user can see; it never changes data and calls no language model.
"""
from apxw import c, g
import finance_pages as FIN
import sales_pages as SAL

A = X = None
PAGES = []
NAV = []

COMPANIES = "select legal_name || ' (' || company_code || ')' d, company_id r from AFD_BI_COMPANIES_V order by 1"


def esc(s):
    return A.esc_html(s)


def head(title, desc, crumb=True, icon="fa-question-circle"):
    crumbs = ('<nav class="af-crumbs" aria-label="Breadcrumb"><a href="f?p=&APP_ID.:70000:&SESSION.">Help</a></nav>'
              if crumb else "")
    return A.region_static("head", "Header", 5,
        f'<div class="af-page-head"><div class="af-page-head__icon"><span class="fa {icon}" aria-hidden="true"></span></div>'
        f'<div class="af-page-head__text">{crumbs}<h1>{esc(title)}</h1><p>{esc(desc)}</p></div></div>',
        css="af-head-region")


def page(pid, title, members, protection=None):
    assert 70000 <= pid <= 70999, pid
    p = A.app_page(pid, title, f"HELP-{pid}", title, "AUTHENTICATED", group="workspace", members=[])
    if protection:
        for m in p.members:
            if getattr(m, "name", None) == "security":
                m.props["pageAccessProtection"] = protection
    p.add(*[m for m in members if m is not None])
    A.write_page(p)
    PAGES.append((pid, title))
    return p


def text_item(name, seq, region, label, span, new_row=True):
    return FIN.item(name, "textField", seq, region, label, span=span, new_row=new_row,
                    appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"})


def help_centre():
    P = "P70000"
    page(70000, "Help Centre", [
        head("Help Centre", "Step-by-step help for every module. Search, or browse the topics.", crumb=False),
        SAL.form_region("search", "Search help", 10),
        text_item(f"{P}_Q", 10, "search", "What do you need help with?", 8),
        A.button("search_btn", "SEARCH", "Search", 10, "search", slot="next", hot=True, icon="fa-search"),
        A.branch_page("again", "Search", 10, 70000),
        A.region_static("assistant", "Guides and assistant", 15, SAL.cards([
            (70100, "Ask the assistant", "Figures, reports and help for your companies, in plain questions. Read-only.", "fa-comments-o"),
            (70004, "Workflows", "Each module from start to finish, step by step, with the page for every step.", "fa-sitemap"),
            (70002, "Page guides", "Every page explained: purpose, fields, actions, next steps and troubleshooting.", "fa-file-text-o"),
            (70003, "A to Z index", "All pages, help articles and glossary terms by letter.", "fa-sort-alpha-asc")])),
        A.region_plsql("results", "Topics", 20,
                       f"return case when :{P}_Q is null then AFD_ASSIST.help_index_html else AFD_ASSIST.help_search_html(:{P}_Q) end;",
                       template="@/standard", css="af-help-results"),
    ])
    P = "P70001"
    page(70001, "Help article", [
        head("Help article", "Steps and the page to open.", icon="fa-book"),
        c("pageItem", f"{P}_CODE", type="hidden").add(g("layout", sequence=10, region="@head", slot="regionBody")),
        A.region_plsql("article", "Article", 10, f"return AFD_ASSIST.help_article_html(:{P}_CODE);", template="@/standard"),
    ])
    NAV.append(("help-centre", "Help Centre", 10, 70000, "help", "fa-book"))


def page_guides():
    P = "P70002"
    pages = ("select page_name || ' (' || page_id || ')' d, page_id r from apex_application_pages "
             "where application_id = :APP_ID and page_id not in (0, 9999) and authorization_scheme is null "
             "order by upper(page_name), page_id")
    page(70002, "Page guide", [
        head("Page guide", "What a page is for, its fields, its actions, what to do next and what to check when something is refused. "
             "Built from the page itself, so it always matches the application.", icon="fa-file-text-o"),
        SAL.form_region("choose", "Page", 10),
        FIN.item(f"{P}_PAGE", "selectList", 10, "choose", "Page", span=6,
                 appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"}, **SAL.sel(pages)),
        A.button("show_btn", "SHOW", "Show", 10, "choose", slot="next", hot=True, icon="fa-search"),
        A.branch_page("again", "Show", 10, 70002),
        A.region_plsql("guide", "Guide", 20,
                       f"return AFD_HELP.page_guide_html(case when regexp_like(:{P}_PAGE, '^[0-9]{{1,6}}$') then to_number(:{P}_PAGE) end);",
                       template="@/standard", css="af-guide-region"),
    # The guide is reached from the navigation bar with the current page id in the URL, which carries no checksum.
    # Help text only: no record is read or changed, and the PL/SQL accepts digits only.
    ], protection="unrestricted")
    P = "P70003"
    page(70003, "A to Z index", [
        head("A to Z index", "Every page, help article and glossary term, by letter.", icon="fa-sort-alpha-asc"),
        c("pageItem", f"{P}_LETTER", type="hidden").add(g("layout", sequence=10, region="@head", slot="regionBody")),
        A.region_plsql("index", "Index", 10, f"return AFD_HELP.az_html(:{P}_LETTER);", template="@/standard", css="af-az-region"),
    ])
    page(70004, "Workflows", [
        head("Workflows", "Each module from start to finish. Follow the steps in order; each opens its page and its guide.", icon="fa-sitemap"),
        A.region_plsql("flows", "Workflows", 10, "return AFD_HELP.workflows_html;", template="@/standard", css="af-workflows"),
    ])
    NAV.append(("help-workflows", "Workflows", 12, 70004, "help", "fa-sitemap"))
    NAV.append(("help-guides", "Page guides", 14, 70002, "help", "fa-file-text-o"))
    NAV.append(("help-az", "A to Z index", 16, 70003, "help", "fa-sort-alpha-asc"))


def assistant():
    P = "P70100"
    init = f"if :{P}_COMPANY_ID is null then select min(company_id) into :{P}_COMPANY_ID from AFD_BI_COMPANIES_V; end if;"
    page(70100, "Assistant", [
        head("Assistant", "Ask about figures, reports and how to do things. Answers come from defined sources and name them; "
             "the assistant never changes anything.", icon="fa-comments-o"),
        A.region_plsql("status", "Status", 8, "return AFD_ASSIST.status_html;"),
        SAL.form_region("ask", "Question", 10),
        FIN.item(f"{P}_COMPANY_ID", "selectList", 10, "ask", "Company", span=4,
                 appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#"},
                 validation={"valueRequired": True}, **SAL.sel(COMPANIES)),
        text_item(f"{P}_QUESTION", 20, "ask", "Your question", 8, new_row=False),
        A.button("ask_btn", "ASK", "Ask", 10, "ask", slot="next", hot=True, icon="fa-paper-plane"),
        A.process_code("defaults", "Defaults", 5, init, point="beforeHeader"),
        A.branch_page("again", "Ask", 10, 70100),
        A.region_plsql("answer", "Answer", 20, f"return AFD_ASSIST.answer_html(:{P}_QUESTION, :{P}_COMPANY_ID);",
                       template="@/standard", css="af-assist-answer").add(
            g("serverSideCondition", type="itemIsNotNull", item=f"{P}_QUESTION"), g("advanced", htmlDomId="answer")),
        A.region_plsql("examples", "Examples", 30, "return AFD_ASSIST.examples_html;", template="@/standard"),
    ])
    NAV.append(("help-assistant", "Assistant", 20, 70100, "help", "fa-comments-o"))


def build(app_A, app_X):
    global A, X
    A, X = app_A, app_X
    PAGES.clear()
    NAV.clear()
    help_centre()
    page_guides()
    assistant()
    return list(PAGES), list(NAV)
