"""Tiny APEXlang writer.

Builds the APEXlang text form described by the Oracle APEX 26.2 component catalog:

    kind identifier (            <- Comp: a component, may nest other components
        prop: value              <- scalar property (one physical line)
        group {                  <- Group: property group (no colon)
            prop: value
        }
        complex: {               <- dict value: complex property (with colon)
            key: value
        }
        array: [                 <- list value: one entry per line
            a
            b
        ]
        code:                    <- ML: multi-line string
            ```plsql
            ...
            ```
    )

Only structure is produced here; which properties exist is decided by the callers,
following the component documents of the catalog and the reference applications.
"""

IND = "    "


class ML:
    """Multi-line string value with an optional language tag (plsql, sql, html, javascript, css)."""

    def __init__(self, text, lang=""):
        self.text = text.strip("\n")
        self.lang = lang


class Group:
    def __init__(self, name, **props):
        self.name = name
        self.props = props


class Comp:
    def __init__(self, kind, ident=None, *members, **props):
        self.kind = kind
        self.ident = ident
        self.members = list(members)   # Group / Comp / (name, value) tuples
        self.props = props

    def add(self, *members):
        self.members.extend(m for m in members if m is not None)
        return self


def _ident(v):
    s = str(v)
    if s == "" or any(c in s for c in ' "{}\n') or s.startswith("//"):
        return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'
    return s


def _scalar(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    s = str(v)
    if "\n" in s:
        raise ValueError("multi-line scalar must use ML(): %r" % s[:60])
    return s


def _prop(name, value, depth, out):
    pad = IND * depth
    if value is None:
        return
    if isinstance(value, ML):
        out.append(f"{pad}{name}:")
        out.append(f"{pad}{IND}```{value.lang}")
        for line in value.text.split("\n"):
            out.append((pad + IND + line) if line.strip() else "")
        out.append(f"{pad}{IND}```")
    elif isinstance(value, dict):
        out.append(f"{pad}{name}: {{")
        for k, v in value.items():
            _prop(k, v, depth + 1, out)
        out.append(f"{pad}}}")
    elif isinstance(value, (list, tuple)):
        if len(value) == 1:
            out.append(f"{pad}{name}: {_scalar(value[0])}")
        else:
            out.append(f"{pad}{name}: [")
            for v in value:
                out.append(f"{pad}{IND}{_scalar(v)}")
            out.append(f"{pad}]")
    else:
        out.append(f"{pad}{name}: {_scalar(value)}")


def _group(g, depth, out):
    if not any(v is not None for v in g.props.values()):
        return
    pad = IND * depth
    out.append(f"{pad}{g.name} {{")
    for k, v in g.props.items():
        _prop(k, v, depth + 1, out)
    out.append(f"{pad}}}")


def render(comp, depth=0, out=None):
    top = out is None
    out = [] if top else out
    pad = IND * depth
    head = f"{pad}{comp.kind} " + (f"{_ident(comp.ident)} " if comp.ident is not None else "") + "("
    out.append(head)
    for k, v in comp.props.items():
        _prop(k, v, depth + 1, out)
    groups = [m for m in comp.members if isinstance(m, Group)]
    kids = [m for m in comp.members if isinstance(m, Comp)]
    for g in groups:
        _group(g, depth + 1, out)
    for c in kids:
        out.append("")
        render(c, depth + 1, out)
    if kids:
        out.append("")
    out.append(f"{pad})")
    if top:
        return "\n".join(out) + "\n"
    return out


def render_all(comps):
    return "\n".join(render(c) for c in comps) + "\n"


def g(name, **props):
    return Group(name, **props)


def c(kind, ident=None, *members, **props):
    return Comp(kind, ident, *members, **props)
