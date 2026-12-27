/*
 * Al Fattah ERP — APEX component file retargeting.
 *
 * Takes a genuine Oracle APEX component export (SQLcl "apex export-components" or App Builder
 * "Export > Components") made from the reference application, plus two outputs of
 * A07_TARGET_COMPONENT_IDS_READ_ONLY.sql (one from the reference application, one from the
 * application that will receive the components), and writes the same export with:
 *   - the header naming the target workspace id, application id and parsing schema as literals,
 *     exactly as APEX writes them, so App Builder reads the file and accepts it for that application;
 *   - every reference to a shared component that already exists in the target (navigation list,
 *     page group, authorization scheme, build option, LOV) pointing at the target's own id, so a
 *     replaced list replaces the target's list instead of creating a second one.
 *   - every component the file itself creates (pages, regions, items, list entries ...) moved to a
 *     fresh id range with one random offset between 10^11 and 10^12, the same convention as
 *     apex_application_install.generate_offset, because component ids are primary keys across the whole
 *     APEX instance and the exported ids may already be taken there.
 * Nothing else is changed: component definitions and Universal Theme template ids (instance-wide
 * constants) stay as exported.
 *
 * It refuses to write a file when:
 *   - the export is not a literal native component export (for example an APEXlang trace);
 *   - a reference cannot be resolved in the target;
 *   - the file would replace an existing page that is not owned by the module, or an existing list,
 *     and the target has regions, items, buttons or list entries that the file does not contain
 *     (they would be lost) — the preservation review.
 *
 * Runs in a browser (APEX_COMPONENT_RETARGET.html, offline) and in Node:
 *   node apex_retarget.js generate --template f165858.sql --source source_a07.txt
 *        --target target_a07.txt --owned 30000-30999 --out f165858_target.sql
 *   node apex_retarget.js html --template f165858.sql --source source_a07.txt --owned 30000-30999
 *        --title "Purchase Management" --out APEX_COMPONENT_RETARGET.html
 */
(function (root) {
  'use strict';

  var KINDS = { LIST: 'navigation list', PAGEGROUP: 'page group', AUTHZ: 'authorization scheme',
                BUILDOPT: 'build option', LOV: 'list of values' };

  function parseA07(text, label) {
    var lines = String(text).replace(/\r/g, '').split('\n').map(function (l) { return l.trim(); });
    var start = lines.indexOf('AFTARGET|1');
    if (start < 0) throw new Error(label + ': the A07 output was not found (no "AFTARGET|1" line). Paste the whole output from AFTARGET to END.');
    var out = { app: {}, comps: [], entries: [], pages: {}, detail: {}, detailPages: [], templates: [] };
    var n = 0, ended = false;
    for (var i = start; i < lines.length; i++) {
      var l = lines[i];
      if (!l) continue;
      if (!/^[A-Z]+\|/.test(l)) continue;           // tool chrome between lines (SQL Workshop, SQL*Plus)
      n++;
      var p = l.split('|');
      var k = p[0];
      if (k === 'END') {
        if (Number(p[1]) !== n) throw new Error(label + ': the A07 output is incomplete (' + n + ' of ' + p[1] + ' lines). Copy it again from AFTARGET to END.');
        ended = true; break;
      }
      if (k === 'ERROR') throw new Error(label + ': ' + p.slice(1).join('|'));
      if (k === 'APP') out.app[p[1]] = p.slice(2).join('|');
      else if (KINDS[k]) out.comps.push({ kind: k, id: p[1], staticId: p[2], name: p.slice(3).join('|') });
      else if (k === 'LISTENTRY') out.entries.push({ listId: p[1], id: p[2], parentId: p[3], seq: p[4], staticId: p[5], target: p[6], text: p.slice(7).join('|') });
      else if (k === 'PAGE') out.pages[p[1]] = p.slice(2).join('|');
      else if (k === 'TEMPLATE') out.templates.push({ id: p[1], key: p[2], type: p.slice(3).join('|') });
      else if (k === 'REGION' || k === 'ITEM' || k === 'BUTTON') {
        var d = out.detail[p[1]] || (out.detail[p[1]] = { REGION: [], ITEM: [], BUTTON: [] });
        d[k].push(p.slice(2).join('|'));
      } else if (k === 'DETAIL') out.detailPages = out.detailPages.concat(p[1].split(':').filter(Boolean));   // one or more lines
    }
    if (!ended) throw new Error(label + ': the A07 output has no END line. Copy it again from AFTARGET to END.');
    ['WORKSPACE_ID', 'APPLICATION_ID', 'OWNER', 'APEX_VERSION'].forEach(function (key) {
      if (!out.app[key]) throw new Error(label + ': the A07 output has no ' + key + ' line.');
    });
    if (!/^\d+$/.test(out.app.WORKSPACE_ID) || !/^\d+$/.test(out.app.APPLICATION_ID)) throw new Error(label + ': workspace or application id is not a number.');
    if (!/^[A-Z][A-Z0-9_$#]*$/.test(out.app.OWNER)) throw new Error(label + ': unexpected parsing schema name.');
    return out;
  }

  // Splits the export into its statements' parameter values that matter here.
  function parseTemplate(sql) {
    var t = { sql: sql, errors: [] };
    var hb = /wwv_flow_imp\.import_begin\s*\(([\s\S]*?)\);/.exec(sql);
    if (!hb) { t.errors.push('no wwv_flow_imp.import_begin call: not an APEX export file'); return t; }
    function lit(name, re) {
      var m = new RegExp('p_' + name + '=>' + re).exec(hb[1]);
      if (!m) t.errors.push('the header has no literal p_' + name + ' (App Builder shows blank import details for such files)');
      return m && m[1];
    }
    t.version = lit('version_yyyy_mm_dd', "'([0-9.]+)'");
    t.release = lit('release', "'([0-9.]+)'");
    t.ws = lit('default_workspace_id', '(\\d+)\\s*[,)\\n]');
    t.app = lit('default_application_id', '(\\d+)\\s*[,)\\n]');
    t.offset = lit('default_id_offset', '(\\d+)\\s*[,)\\n]');
    t.owner = lit('default_owner', "'([A-Z0-9_$#]+)'");
    if (/p_is_apexlang|wwv_imp_util\.|get_workspace_id|wwv_flow_application_install\.get_application_id/.test(sql.slice(0, hb.index + hb[0].length)) ||
        /p_is_apexlang|wwv_imp_util\./.test(sql))
      t.errors.push('the file is an APEXlang-generated script, not a native component export');
    if (!/--\s+Export Type:\s+Component Export/.test(sql)) t.errors.push('the file is not a component export (no "Export Type: Component Export")');
    if (!/wwv_flow_imp\.g_mode\s*:=\s*'REPLACE'/.test(sql)) t.errors.push("the file does not set wwv_flow_imp.g_mode := 'REPLACE'");
    if (!/wwv_flow_imp\.import_end\s*\(/.test(sql)) t.errors.push('the file has no wwv_flow_imp.import_end call (truncated?)');
    if (t.offset && t.offset !== '0') t.errors.push('the export has a non-zero id offset (' + t.offset + '); export the reference application again');
    var mf = /--\s+Manifest\n([\s\S]*?)--\s+Manifest End/.exec(sql);
    t.manifest = [];
    if (mf) mf[1].replace(/--\s+([A-Z_ ]+):\s+(\S+)/g, function (_, k, v) { t.manifest.push({ type: k.trim(), name: v }); });
    else t.errors.push('the file has no component manifest');
    t.defs = {};
    sql.replace(/[\s,(]p_id=>wwv_flow_imp\.id\((\d+)\)/g, function (_, id) { t.defs[id] = true; });
    // Theme template references are plain literals (APEX writes them without wwv_flow_imp.id).
    t.templates = {};
    sql.replace(/[\s,(](p_\w*template\w*)=>(\d{6,})\b/g, function (_, p, id) { (t.templates[id] = t.templates[id] || {})[p] = true; });
    t.refs = {};
    sql.replace(/[\s,(](p_\w+)=>wwv_flow_imp\.id\((\d+)\)/g, function (_, p, id) {
      if (p !== 'p_id') (t.refs[id] = t.refs[id] || {})[p] = ((t.refs[id] || {})[p] || 0) + 1;
    });
    // Pages, lists and the names of what they contain, for the preservation review.
    t.pages = {}; t.lists = {};
    var blocks = sql.split(/\nprompt --application\//);
    blocks.forEach(function (b) {
      var pm = /^pages\/page_(\d+)\n/.exec(b);
      if (pm) {
        var pg = t.pages[String(Number(pm[1]))] = { REGION: [], ITEM: [], BUTTON: [] };
        var nm = /wwv_flow_imp_page\.create_page\([\s\S]*?,p_name=>'((?:[^']|'')*)'/.exec(b);
        pg.name = nm ? nm[1].replace(/''/g, "'") : '';
        b.replace(/wwv_flow_imp_page\.create_page_plug\([\s\S]*?,p_plug_name=>'((?:[^']|'')*)'/g, function (_, v) { pg.REGION.push(v.replace(/''/g, "'")); });
        b.replace(/wwv_flow_imp_page\.create_page_item\([\s\S]*?,p_name=>'((?:[^']|'')*)'/g, function (_, v) { pg.ITEM.push(v.replace(/''/g, "'")); });
        b.replace(/wwv_flow_imp_page\.create_page_button\([\s\S]*?,p_button_name=>'((?:[^']|'')*)'/g, function (_, v) { pg.BUTTON.push(v.replace(/''/g, "'")); });
      }
      var lm = /wwv_flow_imp_shared\.create_list\(\s*p_id=>wwv_flow_imp\.id\((\d+)\)\s*,p_name=>'((?:[^']|'')*)'(?:\s*,p_static_id=>'([^']*)')?/.exec(b);
      if (lm) {
        var li = t.lists[lm[1]] = { name: lm[2].replace(/''/g, "'"), staticId: lm[3] || '', items: [] };
        b.replace(/wwv_flow_imp_shared\.create_list_item\(([\s\S]*?)\n\);/g, function (_, body) {
          function v(p) { var m = new RegExp(',p_' + p + "=>'((?:[^']|'')*)'").exec(body); return m ? m[1].replace(/''/g, "'") : ''; }
          li.items.push({ staticId: v('static_id'), text: v('list_item_link_text'), target: v('list_item_link_target') });
        });
      }
    });
    if (!Object.keys(t.pages).length && !Object.keys(t.lists).length) t.errors.push('the file contains no pages and no lists');
    return t;
  }

  function verCmp(a, b) {
    var x = String(a).split('.').map(Number), y = String(b).split('.').map(Number);
    for (var i = 0; i < Math.max(x.length, y.length); i++) { var d = (x[i] || 0) - (y[i] || 0); if (d) return d; }
    return 0;
  }

  // A random integer in [10^11, 10^12), as apex_application_install.generate_offset uses.
  function randomOffset() {
    var c = (typeof globalThis !== 'undefined' && globalThis.crypto && globalThis.crypto.getRandomValues) ? globalThis.crypto : null;
    var r = new Uint32Array(2);
    if (c) c.getRandomValues(r); else { r[0] = Math.random() * 4294967296; r[1] = Math.random() * 4294967296; }
    var n = (BigInt(r[0]) << 32n) | BigInt(r[1]);
    return (100000000000n + n % 900000000000n).toString();
  }

  function normTarget(s) { return String(s || '').replace(/\s+/g, '').toLowerCase(); }

  function retarget(sql, sourceText, targetText, opts) {
    opts = opts || {};
    var owned = opts.owned || null;                 // [from, to] page range owned by the module
    var report = [], errors = [], warnings = [];
    var t = parseTemplate(sql);
    var src, tgt;
    try { src = parseA07(sourceText, 'Reference application A07 output'); } catch (e) { errors.push(e.message); }
    try { tgt = parseA07(targetText, 'Target application A07 output'); } catch (e) { errors.push(e.message); }
    errors = errors.concat(t.errors);
    if (errors.length) return { ok: false, errors: errors, warnings: warnings, report: report };

    if (src.app.WORKSPACE_ID !== t.ws || src.app.APPLICATION_ID !== t.app)
      errors.push('the reference A07 output (workspace ' + src.app.WORKSPACE_ID + ', application ' + src.app.APPLICATION_ID +
                  ') does not belong to the export (workspace ' + t.ws + ', application ' + t.app + ')');
    var tv = tgt.app.APEX_VERSION.split('.').slice(0, 2).join('.'), rv = t.release.split('.').slice(0, 2).join('.');
    if (verCmp(tv, rv) < 0) errors.push('the target runs APEX ' + tgt.app.APEX_VERSION + '; this export needs APEX ' + rv + ' or later');
    else if (tv !== rv) warnings.push('the export comes from APEX ' + t.release + ' and the target runs APEX ' + tgt.app.APEX_VERSION + '; App Builder upgrades the components while importing');

    // Shared component id map: reference id -> target id, matched by static id, then by name.
    var srcById = {}, tgtByKey = {};
    src.comps.forEach(function (c) { srcById[c.id] = c; });
    tgt.comps.forEach(function (c) {
      if (c.staticId) tgtByKey[c.kind + '|s|' + c.staticId] = c;
      tgtByKey[c.kind + '|n|' + c.name.toUpperCase()] = tgtByKey[c.kind + '|n|' + c.name.toUpperCase()] || c;
    });
    var map = {}, mapped = [];
    var ids = Object.keys(t.refs).concat(Object.keys(t.lists));
    ids.forEach(function (id) {
      if (map[id] !== undefined) return;
      var c = srcById[id];
      if (c) {
        var hit = (c.staticId && tgtByKey[c.kind + '|s|' + c.staticId]) || tgtByKey[c.kind + '|n|' + c.name.toUpperCase()];
        if (hit) { map[id] = hit.id; mapped.push(KINDS[c.kind] + ' "' + c.name + '": ' + id + ' -> ' + hit.id); return; }
        if (t.defs[id]) return;                     // the file creates it; the target does not have it yet
        errors.push('the file refers to the ' + KINDS[c.kind] + ' "' + c.name + '" (static id "' + c.staticId + '"), which application ' +
                    tgt.app.APPLICATION_ID + ' does not have; install the module\'s shared components first');
        return;
      }
      if (t.defs[id]) return;
      errors.push('the file refers to component id ' + id + ' (' + Object.keys(t.refs[id] || {}).join(', ') +
                  '), which is neither in the file nor a shared component of the reference application');
    });

    // Theme templates: the same id must exist in the target; if the target's theme copy uses other ids,
    // the template with the same static id / internal name and type is used.
    var tmap = {};
    if (!tgt.templates.length) errors.push('the target A07 output has no TEMPLATE lines; run the A07 script from this release');
    else Object.keys(t.templates).forEach(function (id) {
      if (tgt.templates.some(function (x) { return x.id === id; })) return;
      var s = src.templates.filter(function (x) { return x.id === id; })[0];
      var hit = s && tgt.templates.filter(function (x) { return x.key === s.key && x.type === s.type; })[0];
      if (hit) { tmap[id] = hit.id; mapped.push('template ' + s.type + ' "' + s.key + '": ' + id + ' -> ' + hit.id); }
      else errors.push('the file uses theme template ' + id + (s ? ' (' + s.type + ' "' + s.key + '")' : '') + ', which application ' +
                       tgt.app.APPLICATION_ID + ' does not have');
    });

    // Preservation review: existing lists and pages that the file replaces.
    var allow = opts.allowRemoval === true;
    Object.keys(t.lists).forEach(function (lid) {
      var target = map[lid];
      var existing = tgt.comps.filter(function (c) { return c.kind === 'LIST' && c.id === target; })[0];
      var L = t.lists[lid];
      if (!existing) { report.push('List "' + L.name + '": new (' + L.items.length + ' entries)'); return; }
      var entries = tgt.entries.filter(function (e) { return e.listId === target; });
      if (!entries.length && tgt.entries.length === 0 && L.staticId !== 'navigation-menu')
        warnings.push('list "' + L.name + '": the A07 output lists entries of the Navigation Menu only; review this list in App Builder');
      var lost = entries.filter(function (e) {
        return !L.items.some(function (i) {
          if (e.staticId && i.staticId) return e.staticId === i.staticId;
          return normTarget(i.target) === normTarget(e.target) && i.text === e.text;
        });
      });
      lost.forEach(function (e) {
        (allow ? warnings : errors).push('list "' + L.name + '": the target entry "' + e.text + '" (' + (e.target || 'no link') +
          ') is not in the file and would be removed');
      });
      report.push('List "' + L.name + '": replaces target list ' + target + ' (' + entries.length + ' entries now, ' + L.items.length + ' after import; ' +
                  (L.items.length - entries.length + lost.length) + ' added, ' + lost.length + ' removed)');
    });
    var newPages = [], replaced = [], ownedReplaced = [];
    Object.keys(t.pages).sort(function (a, b) { return a - b; }).forEach(function (pid) {
      if (tgt.pages[pid] === undefined) { newPages.push(pid); return; }
      var P = t.pages[pid], n = Number(pid);
      var isOwned = owned && n >= owned[0] && n <= owned[1];
      if (isOwned) { ownedReplaced.push(pid); return; }
      var d = tgt.detail[pid];
      if (tgt.detailPages.indexOf(pid) < 0) {
        errors.push('page ' + pid + ' "' + tgt.pages[pid] + '" exists in the target and is outside the module range; add it to c_detail_pages in A07 so its content can be reviewed');
        return;
      }
      d = d || { REGION: [], ITEM: [], BUTTON: [] };
      ['REGION', 'ITEM', 'BUTTON'].forEach(function (k) {
        d[k].forEach(function (name) {
          if (P[k].indexOf(name) < 0)
            (allow ? warnings : errors).push('page ' + pid + ': the target ' + k.toLowerCase() + ' "' + name + '" is not in the file and would be removed');
        });
      });
      replaced.push(pid + ' "' + tgt.pages[pid] + '" (' + d.REGION.length + ' regions, ' + d.ITEM.length + ' items, ' + d.BUTTON.length +
                    ' buttons in the target; all kept by name, ' + P.REGION.length + ' regions, ' + P.ITEM.length + ' items, ' + P.BUTTON.length + ' buttons after import)');
    });
    if (errors.length) return { ok: false, errors: errors, warnings: warnings, report: report };

    // Rewrite: header literals, manifest/prompt comments, mapped references.
    var out = sql.replace(/(wwv_flow_imp\.import_begin\s*\([\s\S]*?\);)/, function (h) {
      return h.replace(/(p_default_workspace_id=>)\d+/, '$1' + tgt.app.WORKSPACE_ID)
              .replace(/(p_default_application_id=>)\d+/, '$1' + tgt.app.APPLICATION_ID)
              .replace(/(p_default_owner=>')[^']*'/, '$1' + tgt.app.OWNER + "'");
    });
    out = out.replace(new RegExp('^prompt APPLICATION ' + t.app + ' - ', 'm'), 'prompt APPLICATION ' + tgt.app.APPLICATION_ID + ' - ')
             .replace(new RegExp('^(--\\s+Application:\\s+)' + t.app + '$', 'm'), '$1' + tgt.app.APPLICATION_ID);
    var offset = BigInt(opts.idOffset || randomOffset()), changes = 0, moved = {}, known = {};
    tgt.comps.concat(tgt.entries, tgt.templates).forEach(function (c) { known[c.id] = true; });
    var clash = Object.keys(t.defs).filter(function (id) { return map[id] === undefined && known[String(BigInt(id) + offset)]; });
    if (clash.length) return { ok: false, errors: ['id offset ' + offset + ' clashes with existing target ids; generate again'], warnings: warnings, report: report };
    out = out.replace(/wwv_flow_imp\.id\((\d+)\)/g, function (all, id) {
      if (map[id] !== undefined) { changes++; return 'wwv_flow_imp.id(' + map[id] + ')'; }
      if (t.defs[id]) { moved[id] = true; return 'wwv_flow_imp.id(' + (BigInt(id) + offset) + ')'; }
      return all;
    });
    out = out.replace(/([\s,(]p_\w*template\w*=>)(\d{6,})\b/g, function (all, p, id) {
      if (tmap[id]) { changes++; return p + tmap[id]; }
      return all;
    });
    out = out.replace(/(--\s+Manifest\n)([\s\S]*?)(--\s+Manifest End)/, function (_, a, body, z) {
      return a + body.replace(/(--\s+LIST:\s+)(\d+)/g, function (all, p, id) { return map[id] ? p + map[id] : all; }) + z;
    });

    // Check the result the way the generator expects App Builder to read it.
    var check = parseTemplate(out);
    if (check.errors.length || check.ws !== tgt.app.WORKSPACE_ID || check.app !== tgt.app.APPLICATION_ID || check.owner !== tgt.app.OWNER)
      return { ok: false, errors: ['internal check of the generated file failed: ' + check.errors.join('; ')], warnings: warnings, report: report };

    var head = [
      'Target: workspace ' + (tgt.app.WORKSPACE || '') + ' (id ' + tgt.app.WORKSPACE_ID + '), application ' + tgt.app.APPLICATION_ID +
        (tgt.app.ALIAS ? ' (' + tgt.app.ALIAS + ')' : '') + ', parsing schema ' + tgt.app.OWNER + ', APEX ' + tgt.app.APEX_VERSION,
      'Export: APEX ' + t.release + ' (file format ' + t.version + '), reference application ' + t.app + ', ' +
        t.manifest.length + ' components in the manifest',
      'Theme templates used: ' + Object.keys(t.templates).length + ', all present in the target' +
        (Object.keys(tmap).length ? ' (' + Object.keys(tmap).length + ' matched by name)' : ' with the same ids'),
      'Pages: ' + Object.keys(t.pages).length + ' in the file; ' + newPages.length + ' new' +
        (newPages.length ? ' (' + newPages[0] + (newPages.length > 1 ? ' .. ' + newPages[newPages.length - 1] : '') + ')' : '') +
        '; ' + (replaced.length + ownedReplaced.length) + ' replaced' +
        (ownedReplaced.length ? '; module pages replaced by this version: ' + ownedReplaced.length + ' (' + ownedReplaced[0] +
          (ownedReplaced.length > 1 ? ' .. ' + ownedReplaced[ownedReplaced.length - 1] : '') + ')' : '') +
        (replaced.length ? '; other existing pages replaced after review: ' + replaced.join('; ') : '')
    ];
    return { ok: true, sql: out, errors: [], warnings: warnings,
             report: head.concat(report, mapped.map(function (m) { return 'Id: ' + m; }), ['References to existing target components rewritten: ' + changes,
                     'Components created by the file: ' + Object.keys(moved).length + ', ids moved by offset ' + offset]),
             fileName: 'f' + tgt.app.APPLICATION_ID + '_components.sql' };
  }

  var api = { parseA07: parseA07, parseTemplate: parseTemplate, retarget: retarget };
  if (typeof module === 'object' && module.exports) module.exports = api;
  else root.ApexRetarget = api;

  // ---------------------------------------------------------------- Node command line
  if (typeof require === 'function' && typeof module === 'object' && require.main === module) {
    var fs = require('fs'), path = require('path'), crypto = require('crypto');
    var argv = process.argv.slice(2), cmd = argv.shift(), a = {};
    for (var i = 0; i < argv.length; i += 2) a[argv[i].replace(/^--/, '')] = argv[i + 1];
    function rd(f) { return fs.readFileSync(f, 'utf8'); }
    function range(s) { if (!s) return null; var m = /^(\d+)-(\d+)$/.exec(s); if (!m) throw new Error('--owned must look like 30000-30999'); return [Number(m[1]), Number(m[2])]; }
    try {
      if (cmd === 'generate') {
        var r = retarget(rd(a.template), rd(a.source), rd(a.target), { owned: range(a.owned), allowRemoval: a['allow-removal'] === 'yes', idOffset: a['id-offset'] });
        r.report.forEach(function (l) { console.log(l); });
        r.warnings.forEach(function (l) { console.log('WARNING: ' + l); });
        if (!r.ok) { r.errors.forEach(function (l) { console.error('ERROR: ' + l); }); process.exit(1); }
        fs.writeFileSync(a.out, r.sql, 'utf8');
        console.log('Written ' + a.out + ' (' + Buffer.byteLength(r.sql) + ' bytes, sha256 ' + crypto.createHash('sha256').update(r.sql, 'utf8').digest('hex') + ')');
      } else if (cmd === 'html') {
        var tpl = rd(a.template), src = rd(a.source);
        var p = parseTemplate(tpl); if (p.errors.length) throw new Error(p.errors.join('; '));
        parseA07(src, 'Reference A07 output');
        var page = rd(path.join(__dirname, 'retarget_page.html'));
        function js(s) { return JSON.stringify(s).replace(/</g, '\\u003c').replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029'); }
        var data = 'window.AF_BUNDLE = {title:' + js(a.title || 'APEX components') + ',owned:' + JSON.stringify(range(a.owned)) +
                   ',template:' + js(tpl) + ',source:' + js(src) + ',templateSha256:' + js(crypto.createHash('sha256').update(tpl, 'utf8').digest('hex')) + '};';
        var lib = rd(__filename);
        if (/<\/script/i.test(lib)) throw new Error('the library source contains a closing script tag');
        var parts = { TITLE: (a.title || 'APEX components').replace(/[<&]/g, ''), LIB: lib, DATA: data };
        // One pass, so that marker text inside the inserted library is left alone.
        var html = page.replace(/\/\*AF_(TITLE|LIB|DATA)\*\//g, function (_, k) { return parts[k]; });
        fs.writeFileSync(a.out, html, 'utf8');
        console.log('Written ' + a.out + ' (' + Buffer.byteLength(html) + ' bytes)');
      } else if (cmd === 'check') {
        var c = parseTemplate(rd(a.file));
        console.log(JSON.stringify({ ws: c.ws, app: c.app, owner: c.owner, release: c.release, version: c.version, offset: c.offset,
          manifest: c.manifest.length, pages: Object.keys(c.pages).length, lists: Object.keys(c.lists).length, errors: c.errors }, null, 1));
        if (c.errors.length) process.exit(1);
      } else {
        console.error('usage: apex_retarget.js generate|html|check ...'); process.exit(2);
      }
    } catch (e) { console.error('ERROR: ' + e.message); process.exit(1); }
  }
})(this);
