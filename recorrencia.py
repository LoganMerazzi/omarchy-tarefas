"""Tarefas recorrentes: regra RRULE (RFC 5545, subconjunto) e próxima ocorrência.

A regra fica na tarefa como texto RRULE, o mesmo que vai para o CalDAV:
  FREQ=DAILY
  FREQ=WEEKLY;BYDAY=MO,WE,FR
  FREQ=MONTHLY;BYMONTHDAY=10
  FREQ=YEARLY;BYMONTH=3;BYMONTHDAY=10

Entendido daqui: FREQ, INTERVAL, BYDAY (só dias da semana, sem "1MO"),
BYMONTHDAY, BYMONTH e UNTIL. COUNT e o resto são ignorados (a série não acaba).
Dia que não existe no mês (31 em abril, 29/02) cai no último dia do mês.
"""

import calendar
import datetime as dt
import re

DAYS = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"]
DAY_NAMES = ["seg", "ter", "qua", "qui", "sex", "sáb", "dom"]
FREQS = ("DAILY", "WEEKLY", "MONTHLY", "YEARLY")

# Palavras (já sem acento) que, depois de "todo/toda/todos/todas", dizem a frequência.
_UNITS = {"dia": "DAILY", "dias": "DAILY", "semana": "WEEKLY", "semanas": "WEEKLY",
          "mes": "MONTHLY", "meses": "MONTHLY", "ano": "YEARLY", "anos": "YEARLY"}
ADVERBS = {"diariamente": "DAILY", "semanalmente": "WEEKLY", "mensalmente": "MONTHLY", "anualmente": "YEARLY"}
# Usadas só no comando `repetir`, onde não há título para confundir.
BARE = {"diario": "DAILY", "diaria": "DAILY", "semanal": "WEEKLY", "mensal": "MONTHLY", "anual": "YEARLY"}
EVERY = ("todo", "toda", "todos", "todas")


# ── Texto ───────────────────────────────────────────────────────────────────

def _weekday(word, weekdays):
    """'seg' / 'segundas' / 'sextas-feiras' → (0..6, plural?), ou (None, False)."""
    w = re.sub(r"s?-feiras$", "-feira", word)      # "sextas-feiras" → "sexta-feira"
    if w in weekdays:
        return weekdays[w], w != word
    if w.endswith("s") and w[:-1] in weekdays:
        return weekdays[w[:-1]], True
    return None, False


_JOIN = ("e", "a", "as", "o", "os", "na", "no", "nas", "nos", "aos")
LEADS = ("as", "aos", "nas", "nos")      # "às segundas", "aos sábados", "nas terças"


def _days(fw, j):
    """Lista de dias da semana a partir de fw[j]: (dias, algum no plural?, índice depois)."""
    days, plural = [], False
    while j < len(fw):
        d, pl = _weekday(fw[j], _days.weekdays)
        if d is not None:
            if d not in days:
                days.append(d)
            plural = plural or pl
            j += 1
        elif fw[j] in _JOIN and j + 1 < len(fw) and _weekday(fw[j + 1], _days.weekdays)[0] is not None:
            j += 1
        else:
            break
    return sorted(days), plural, j


def read(fw, i, weekdays):
    """Lê uma recorrência a partir de fw[i] (palavras já normalizadas).

    Devolve (regra, quantas palavras consumiu) ou (None, 0). A regra é um dict
    com freq e, se o texto disse, byday / bymonthday.
    """
    _days.weekdays = weekdays
    w = fw[i]
    if w in ADVERBS:
        return {"freq": ADVERBS[w]}, 1
    if w not in EVERY:
        # Sem "toda": vale como recorrência se são vários dias ("seg, qua e sex")
        # ou algum no plural ("às segundas"). "na segunda" sozinho é data única.
        start = i + 1 if w in LEADS else i
        days, plural, end = _days(fw, start)
        if days and (len(days) > 1 or plural):
            return {"freq": "WEEKLY", "byday": days}, end - i
        return None, 0
    j = i + 1
    if j < len(fw) and fw[j] in ("os", "as", "o", "a"):
        j += 1
    if j >= len(fw):
        return None, 0
    nxt = fw[j]
    if nxt in ("dia", "mes"):
        # "todo dia 5" / "todo mês dia 5" → mensal no dia 5
        k = j + 1
        if nxt == "mes" and k < len(fw) and fw[k] == "dia":
            k += 1
        if k < len(fw) and fw[k].isdigit() and 1 <= int(fw[k]) <= 31:
            return {"freq": "MONTHLY", "bymonthday": int(fw[k])}, k + 1 - i
    if nxt in _UNITS:
        return {"freq": _UNITS[nxt]}, j + 1 - i
    days, _, end = _days(fw, j)
    if days:
        return {"freq": "WEEKLY", "byday": days}, end - i
    return None, 0


def read_command(text, weekdays, fold):
    """Texto do comando `repetir` → regra parcial, 'nunca' → False, não entendeu → None."""
    fw = [fold(x).strip(",.;") for x in text.split()]
    fw = [x for x in fw if x]
    if not fw:
        return None
    if fw[0] in ("nunca", "nao", "parar", "remover", "sem"):
        return False
    if len(fw) == 1 and fw[0] in BARE:
        return {"freq": BARE[fw[0]]}
    if fw[0] not in EVERY and fw[0] not in ADVERBS:
        fw = ["toda"] + fw          # "seg qua sex" → "toda seg qua sex"
    rule, n = read(fw, 0, weekdays)
    return rule if rule and n == len(fw) else None


# ── RRULE ───────────────────────────────────────────────────────────────────

def anchor(rule, due):
    """Completa a regra com o que vem do vencimento e devolve o texto RRULE."""
    d = dt.datetime.fromtimestamp(due).date() if isinstance(due, (int, float)) else due
    parts = ["FREQ=" + rule["freq"]]
    if rule.get("interval", 1) > 1:
        parts.append("INTERVAL=%d" % rule["interval"])
    if rule["freq"] == "WEEKLY":
        parts.append("BYDAY=" + ",".join(DAYS[x] for x in (rule.get("byday") or [d.weekday()])))
    elif rule["freq"] == "MONTHLY":
        parts.append("BYMONTHDAY=%d" % (rule.get("bymonthday") or d.day))
    elif rule["freq"] == "YEARLY":
        parts.append("BYMONTH=%d" % d.month)
        parts.append("BYMONTHDAY=%d" % d.day)
    return ";".join(parts)


def parse_rrule(s):
    """'FREQ=WEEKLY;BYDAY=MO,WE' → dict, ou None se não der para usar."""
    if not s:
        return None
    r = {}
    for part in s.strip().split(";"):
        if "=" not in part:
            continue
        k, v = part.split("=", 1)
        r[k.strip().upper()] = v.strip()
    if r.get("FREQ", "").upper() not in FREQS:
        return None
    out = {"freq": r["FREQ"].upper(), "interval": 1}
    try:
        out["interval"] = max(1, min(366, int(r.get("INTERVAL", "1"))))
    except ValueError:
        pass
    if "BYDAY" in r:
        days = [DAYS.index(x) for x in r["BYDAY"].upper().split(",") if x in DAYS]
        if days:
            out["byday"] = sorted(set(days))
    for key, name in (("BYMONTHDAY", "bymonthday"), ("BYMONTH", "bymonth")):
        try:
            v = int(r[key].split(",")[0])
            if v:
                out[name] = v
        except (KeyError, ValueError):
            pass
    m = re.match(r"(\d{4})(\d{2})(\d{2})", r.get("UNTIL", ""))
    if m:
        try:
            out["until"] = dt.date(*map(int, m.groups()))
        except ValueError:
            pass
    return out


def _day_in(year, month, day):
    last = calendar.monthrange(year, month)[1]
    if day < 0:
        day = last + 1 + day
    return dt.date(year, month, max(1, min(day, last)))


def _after(r, start, d):
    """Próxima data da série depois de `d`. `start`: data de referência para INTERVAL."""
    n = r["interval"]
    if r["freq"] == "DAILY":
        return d + dt.timedelta(days=n)
    if r["freq"] == "WEEKLY":
        days = r.get("byday") or [start.weekday()]
        week0 = start - dt.timedelta(days=start.weekday())
        c = d
        for _ in range(7 * n + 7):
            c += dt.timedelta(days=1)
            weeks = (c - dt.timedelta(days=c.weekday()) - week0).days // 7
            if c.weekday() in days and weeks % n == 0:
                return c
        return d + dt.timedelta(days=7 * n)
    if r["freq"] == "MONTHLY":
        m = d.month - 1 + n
        return _day_in(d.year + m // 12, m % 12 + 1, r.get("bymonthday") or start.day)
    month = r.get("bymonth") or start.month
    day = r.get("bymonthday") or start.day
    return _day_in(d.year + n, month, day)


def next_due(rrule, due, now):
    """Vencimento (epoch) da próxima ocorrência depois de `due`, já no futuro.

    Concluir atrasado pula as ocorrências que já passaram. None se a série
    acabou (UNTIL) ou a regra não serve.
    """
    r = parse_rrule(rrule)
    if not r or not due:
        return None
    cur = dt.datetime.fromtimestamp(due)
    start = cur.date()
    tod = cur.time()
    d = start
    for _ in range(5000):
        d = _after(r, start, d)
        if r.get("until") and d > r["until"]:
            return None
        ts = int(dt.datetime.combine(d, tod).timestamp())
        if ts > now and ts > due:
            return ts
    return None


def first_date(rule, today):
    """Primeira data que casa com a regra, a partir de hoje (inclusive)."""
    if rule["freq"] == "WEEKLY" and rule.get("byday"):
        for add in range(7):
            c = today + dt.timedelta(days=add)
            if c.weekday() in rule["byday"]:
                return c
    if rule["freq"] == "MONTHLY" and rule.get("bymonthday"):
        c = _day_in(today.year, today.month, rule["bymonthday"])
        if c < today:
            m = today.month
            c = _day_in(today.year + m // 12, m % 12 + 1, rule["bymonthday"])
        return c
    return today


# ── Legível ────────────────────────────────────────────────────────────────

def human(rrule):
    r = parse_rrule(rrule)
    if not r:
        return ""
    n = r["interval"]
    if r["freq"] == "DAILY":
        s = "todo dia" if n == 1 else "a cada %d dias" % n
    elif r["freq"] == "WEEKLY":
        days = r.get("byday") or []
        if days == [0, 1, 2, 3, 4]:
            names = "seg a sex"
        else:
            names = ", ".join(DAY_NAMES[x] for x in days)
        s = ("toda " if n == 1 else "a cada %d semanas: " % n) + names if names else "toda semana"
    elif r["freq"] == "MONTHLY":
        day = r.get("bymonthday")
        base = "todo mês" if n == 1 else "a cada %d meses" % n
        s = base + (" (último dia)" if day == -1 else " (dia %d)" % day if day else "")
    else:
        base = "todo ano" if n == 1 else "a cada %d anos" % n
        if r.get("bymonth") and r.get("bymonthday"):
            base += " (%02d/%02d)" % (r["bymonthday"], r["bymonth"])
        s = base
    if r.get("until"):
        s += " até " + r["until"].strftime("%d/%m/%Y")
    return s
