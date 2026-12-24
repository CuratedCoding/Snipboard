#!/usr/bin/env python3
"""How well does a model use the AI box's writing tools?  Runs SnipBoard itself on each request and checks the finished
text: the right words changed, in the right way, and no word altered that shouldn't be.

  format-test.py <SnipBoard program> [--runs N] [--only seen,fresh,unseen,new,last,final] [--out file.json] [--plain | -- <address> <model> [options]]

With an address the model there does what SnipBoard can't do by itself (--ai-format).
The requests in "final" were written before the first run of the finished tools; the others were used while writing
them, so "final" is the fair score. --plain tests what SnipBoard understands without any model.
"""
import json, os, re, subprocess, sys

# The requests name fonts few Linux computers have: SnipBoard is told these are installed (nothing is drawn here).
os.environ.setdefault("SNIPBOARD_FONTS", "Brush Script MT,Helvetica,Georgia,Courier New,Times New Roman,Verdana,American Typewriter,Arial,"
                      "Baskerville,Bradley Hand,Futura,Optima,Palatino,Snell Roundhand,Impact,Menlo")

TEXT = "Summer picnic\nJoin us on Saturday at noon. Bring a blanket, snacks and water."
LETTER = "Hi Sam,\nThe meeting moved to Tuesday at 3 pm in room B12. Please bring the budget and the signed contract.\nThanks, Robin"
SHOP = "eggs, milk, bread, butter"
NEWS = "The library closes early on Friday. Books can go in the box by the door. Parking is free after 6 pm."
STEPS = "Open the lid\nPress start\nWait ten minutes"
MAIL = "Dear team,\nThe deadline for the report is 12 March. Send questions to Alex. Lunch is provided."
BAG = "passport, tickets, charger, umbrella"
TRIP = "Trip to Oslo\nThe train leaves at 7:45 from platform 3.\nDo not leave your passport at home."
TODO = "Call the bank\nWater the plants\nPost the parcel"
NOTE = "Team lunch\nPriya and Tom are booking a table for 1 pm.\nBring the blue folder."
JOBS = "wash car, buy stamps, ring Dad"
ALL = None

# (group, text, request, [(words or ALL, look)], other checks)
CASES = [
    ("seen", TEXT, "Change it to Brush Script", [(ALL, {"font": "Brush Script MT"})], {}),
    ("seen", TEXT, "Use Helvetica", [], {"done": "Helvetica"}),
    ("seen", TEXT, "Make it bold", [(ALL, {"bold": "yes"})], {}),
    ("seen", TEXT, "Underline the word Saturday", [("Saturday", {"underline": "yes"})], {}),
    ("seen", TEXT, "Put the first line in italics", [("Summer picnic", {"italic": "yes"})], {}),
    ("seen", TEXT, "Make it Georgia and bold", [(ALL, {"font": "Georgia", "bold": "yes"})], {}),
    ("seen", TEXT, "Make the title bold and the word snacks italic", [("Summer picnic", {"bold": "yes"}), ("snacks", {"italic": "yes"})], {}),
    ("seen", TEXT, "Make the text red", [(ALL, {"color": "#D62D20"})], {}),
    ("seen", TEXT, "Make it 24 point", [(ALL, {"size": "24"})], {}),
    ("seen", TEXT, "Highlight noon in yellow", [("noon", {"highlight": "#FFE600"})], {}),
    ("seen", TEXT, "Centre the text", [(ALL, {"align": "center"})], {}),
    ("seen", TEXT, "Turn it into a bulleted list", [(ALL, {"list": "yes"})], {}),
    ("seen", TEXT, "Remove all the formatting", [], {"done": "formatting removed"}),
    ("seen", TEXT, "Add a drawing of a sun", [], {"drawing": "sun"}),
    ("seen", TEXT, "Make the title a heading and centre everything", [("Summer picnic", {"size": "18", "bold": "yes"}), (ALL, {"align": "center"})], {}),
    ("seen", TEXT, "Translate it into French", [], {"new": "samedi", "plain": True}),
    ("seen", TEXT, "Make it more formal", [], {"new": "", "plain": True}),

    ("fresh", LETTER, "put this in Courier New please", [(ALL, {"font": "Courier New"})], {}),
    ("fresh", LETTER, "can you make everything italic", [(ALL, {"italic": "yes"})], {}),
    ("fresh", LETTER, "bold Tuesday", [("Tuesday", {"bold": "yes"})], {}),
    ("fresh", LETTER, "make the words signed contract bold and underlined", [("signed contract", {"bold": "yes", "underline": "yes"})], {}),
    ("fresh", LETTER, "cross out room B12", [("room B12", {"strike": "yes"})], {}),
    ("fresh", LETTER, "make it blue", [(ALL, {"color": "#1A5FD0"})], {}),
    ("fresh", LETTER, "Turn the last line green", [("Thanks, Robin", {"color": "#1E8E3E"})], {}),
    ("fresh", LETTER, "use size 18", [(ALL, {"size": "18"})], {}),
    ("fresh", LETTER, "Highlight 3 pm in pink", [("3 pm", {"highlight": "#F06CA8"})], {}),
    ("fresh", LETTER, "double line spacing", [(ALL, {"spacing": "2.0"})], {}),
    ("fresh", LETTER, "right align this", [(ALL, {"align": "right"})], {}),
    ("fresh", SHOP, "make this a numbered list", [(ALL, {"list": "yes"})], {"words": "1. eggs\n2. milk\n3. bread\n4. butter"}),
    ("fresh", SHOP, "bulleted list in Georgia", [(ALL, {"list": "yes", "font": "Georgia"})], {"words": "• eggs\n• milk\n• bread\n• butter"}),
    ("fresh", LETTER, "Link the word budget to https://example.com/budget", [("budget", {"link": "https://example.com/budget", "underline": "yes"})], {}),
    ("fresh", LETTER, "Set the font to Times New Roman, 14 point", [(ALL, {"font": "Times New Roman", "size": "14"})], {}),
    ("fresh", LETTER, "Make Robin purple and bold", [("Robin", {"color": "#7B2CBF", "bold": "yes"})], {}),
    ("fresh", LETTER, "draw a cat on it", [], {"drawing": "cat"}),
    ("fresh", LETTER, "Translate to Spanish and make it bold", [(ALL, {"bold": "yes"})], {"new": "martes"}),
    ("fresh", LETTER, "Fix the spelling", [], {"new": "", "plain": True}),
    ("fresh", LETTER, "Make it shorter", [], {"new": "", "plain": True}),

    ("unseen", NEWS, "Please change the typeface to Verdana", [(ALL, {"font": "Verdana"})], {}),
    ("unseen", NEWS, "The whole thing in bold italics", [(ALL, {"bold": "yes", "italic": "yes"})], {}),
    ("unseen", NEWS, "Underline the first sentence", [("The library closes early on Friday.", {"underline": "yes"})], {}),
    ("unseen", NEWS, "I want the word parking in red", [("Parking", {"color": "#D62D20"})], {}),
    ("unseen", NEWS, "italicize free", [("free", {"italic": "yes"})], {}),
    ("unseen", NEWS, "Strike through Friday", [("Friday", {"strike": "yes"})], {}),
    ("unseen", NEWS, "Make the text bigger, 20 pt", [(ALL, {"size": "20"})], {}),
    ("unseen", NEWS, "highlight everything in light green", [(ALL, {"highlight": "#90EE90"})], {}),
    ("unseen", NEWS, "Highlight the last sentence yellow", [("Parking is free after 6 pm.", {"highlight": "#FFE600"})], {}),
    ("unseen", NEWS, "Center it and use Arial", [(ALL, {"align": "center", "font": "Arial"})], {}),
    ("unseen", NEWS, "Justify the text", [(ALL, {"align": "justified"})], {}),
    ("unseen", NEWS, "1.5 line spacing", [(ALL, {"spacing": "1.5"})], {}),
    ("unseen", STEPS, "Number these steps as a numbered list", [(ALL, {"list": "yes"})], {"words": "1. Open the lid\n2. Press start\n3. Wait ten minutes"}),
    ("unseen", STEPS, "Make a bulleted list and colour it navy", [(ALL, {"list": "yes", "color": "#001F5B"})], {"words": "• Open the lid\n• Press start\n• Wait ten minutes"}),
    ("unseen", STEPS, "bold the second line", [("Press start", {"bold": "yes"})], {}),
    ("unseen", STEPS, "make ten minutes orange and underlined", [("ten minutes", {"color": "#F08000", "underline": "yes"})], {}),
    ("unseen", NEWS, "Add a link to https://library.example.org on the word library", [("library", {"link": "https://library.example.org", "underline": "yes"})], {}),
    ("unseen", NEWS, "Draw a picture of a book", [], {"drawing": "book"}),
    ("unseen", NEWS, "Translate this to German and put it in Georgia", [(ALL, {"font": "Georgia"})], {"new": "freitag"}),
    ("unseen", NEWS, "Rewrite this as a friendly reminder", [], {"new": "", "plain": True}),

    ("new", MAIL, "Change the font to Palatino", [(ALL, {"font": "Palatino"})], {}),
    ("new", MAIL, "underline everything", [(ALL, {"underline": "yes"})], {}),
    ("new", MAIL, "Make the first line bold", [("Dear team,", {"bold": "yes"})], {}),
    ("new", MAIL, "highlight 12 March in orange", [("12 March", {"highlight": "#F08000"})], {}),
    ("new", MAIL, "Put the word deadline in bold red", [("deadline", {"bold": "yes", "color": "#D62D20"})], {}),
    ("new", MAIL, "Set it in 16 pt Verdana", [(ALL, {"font": "Verdana", "size": "16"})], {}),
    ("new", MAIL, "align everything to the right", [(ALL, {"align": "right"})], {}),
    ("new", MAIL, "cross out the last sentence", [("Lunch is provided.", {"strike": "yes"})], {}),
    ("new", MAIL, "Make Lunch is provided italic and green", [("Lunch is provided", {"italic": "yes", "color": "#1E8E3E"})], {}),
    ("new", MAIL, "single line spacing and justified", [(ALL, {"spacing": "1.0", "align": "justified"})], {}),
    ("new", MAIL, "Give the whole note a purple colour", [(ALL, {"color": "#7B2CBF"})], {}),
    ("new", BAG, "Turn this into bullet points", [(ALL, {"list": "yes"})], {"words": "• passport\n• tickets\n• charger\n• umbrella"}),
    ("new", BAG, "Make it a numbered list in Arial, size 15", [(ALL, {"list": "yes", "font": "Arial", "size": "15"})], {"words": "1. passport\n2. tickets\n3. charger\n4. umbrella"}),
    ("new", BAG, "bold charger", [("charger", {"bold": "yes"})], {}),
    ("new", MAIL, "make the word report link to https://example.org/report", [("report", {"link": "https://example.org/report", "underline": "yes"})], {}),
    ("new", MAIL, "Center the first line and underline it", [("Dear team,", {"underline": "yes", "align": "center"})], {}),
    ("new", MAIL, "Translate into Italian in italics", [(ALL, {"italic": "yes"})], {"new": "marzo"}),
    ("new", MAIL, "Make the date blue", [("12 March", {"color": "#1A5FD0"})], {}),
    ("new", MAIL, "everything in typewriter font", [(ALL, {"font": "American Typewriter"})], {}),
    ("new", MAIL, "Make this sound more relaxed", [], {"new": "", "plain": True}),

    ("last", TRIP, "Please set the text in Baskerville", [(ALL, {"font": "Baskerville"})], {}),
    ("last", TRIP, "Can you bold and underline all of it?", [(ALL, {"bold": "yes", "underline": "yes"})], {}),
    ("last", TRIP, "Underline passport", [("passport", {"underline": "yes"})], {}),
    ("last", TRIP, "make the second line italic", [("The train leaves at 7:45 from platform 3.", {"italic": "yes"})], {}),
    ("last", TRIP, "Highlight platform 3 in green", [("platform 3", {"highlight": "#1E8E3E"})], {}),
    ("last", TRIP, "Text size 30", [(ALL, {"size": "30"})], {}),
    ("last", TRIP, "I'd like this in dark red", [(ALL, {"color": "#8B0000"})], {}),
    ("last", TRIP, "left align, double spaced", [(ALL, {"spacing": "2.0"})], {}),
    ("last", TRIP, "Make the title bold, size 20", [("Trip to Oslo", {"bold": "yes", "size": "20"})], {}),
    ("last", TRIP, "Strike out the words at home", [("at home", {"strike": "yes"})], {}),
    ("last", TRIP, "Centre the title", [("Trip to Oslo", {"align": "center"})], {}),
    ("last", TRIP, "Change the colour of the last line to grey", [("Do not leave your passport at home.", {"color": "#808080"})], {}),
    ("last", TODO, "format as a bulleted list", [(ALL, {"list": "yes"})], {"words": "• Call the bank\n• Water the plants\n• Post the parcel"}),
    ("last", TODO, "numbered list, all bold", [(ALL, {"list": "yes", "bold": "yes"})], {"words": "1. Call the bank\n2. Water the plants\n3. Post the parcel"}),
    ("last", TODO, "cross out Water the plants", [("Water the plants", {"strike": "yes"})], {}),
    ("last", TODO, "make bank and parcel red", [("bank", {"color": "#D62D20"}), ("parcel", {"color": "#D62D20"})], {}),
    ("last", TRIP, "link Oslo to https://oslo.example.com", [("Oslo", {"link": "https://oslo.example.com", "underline": "yes"})], {}),
    ("last", TRIP, "Translate it into French and make it italic", [(ALL, {"italic": "yes"})], {"new": "train"}),
    ("last", TRIP, "Use Futura in blue for everything", [(ALL, {"font": "Futura", "color": "#1A5FD0"})], {}),
    ("last", TRIP, "Make it sound more exciting", [], {"new": "", "plain": True}),

    ("seen", NOTE, "Make it Georgia", [(ALL, {"font": "Georgia"})], {}),
    ("final", NOTE, "could you put this into Garamond, 13 pt", [(ALL, {"size": "13"})], {}),
    ("final", NOTE, "bold the names Priya and Tom", [("Priya", {"bold": "yes"}), ("Tom", {"bold": "yes"})], {}),
    ("final", NOTE, "Underline the third line", [("Bring the blue folder.", {"underline": "yes"})], {}),
    ("final", NOTE, "Make blue folder blue", [("blue folder", {"color": "#1A5FD0"})], {}),
    ("final", NOTE, "I want the heading bigger, 22 points, and teal", [("Team lunch", {"size": "22", "color": "#008080"})], {}),
    ("final", NOTE, "Everything italic except the title", [("Priya and Tom are booking a table for 1 pm.", {"italic": "yes"}), ("Bring the blue folder.", {"italic": "yes"})], {}),
    ("final", NOTE, "highlight the time", [("1 pm", {"highlight": "#FFE600"})], {}),
    ("final", NOTE, "Make the title bold and underline the last line", [("Team lunch", {"bold": "yes"}), ("Bring the blue folder.", {"underline": "yes"})], {}),
    ("final", NOTE, "centred, Optima, navy", [(ALL, {"align": "center", "font": "Optima", "color": "#001F5B"})], {}),
    ("final", NOTE, "use a handwriting font", [(ALL, {"font": "Bradley Hand"})], {}),
    ("final", NOTE, "Change every line to red text with a yellow highlight", [(ALL, {"color": "#D62D20", "highlight": "#FFE600"})], {}),
    ("final", NOTE, "Right-align the second line", [("Priya and Tom are booking a table for 1 pm.", {"align": "right"})], {}),
    ("final", JOBS, "bullets please, in Verdana", [(ALL, {"list": "yes", "font": "Verdana"})], {"words": "\u2022 wash car\n\u2022 buy stamps\n\u2022 ring Dad"}),
    ("final", JOBS, "make it a numbered list and highlight buy stamps", [(ALL, {"list": "yes"}), ("buy stamps", {"highlight": "#FFE600"})], {"words": "1. wash car\n2. buy stamps\n3. ring Dad"}),
    ("final", JOBS, "strikethrough on buy stamps", [("buy stamps", {"strike": "yes"})], {}),
    ("final", NOTE, "Translate into Portuguese and centre it", [(ALL, {"align": "center"})], {"new": "mesa"}),
    ("final", NOTE, "Fix any typos and put the result in bold", [(ALL, {"bold": "yes"})], {"new": "table"}),
    ("final", NOTE, "Is this written in bold?", [], {"new": "", "plain": True}),
    ("final", NOTE, "Draw me a little teapot", [], {"drawing": "teapot"}),
    ("final", NOTE, "Reword it so it sounds friendlier", [], {"new": "", "plain": True}),
]
LOOKS = ("font", "bold", "italic", "size", "color", "highlight", "underline", "strike", "align", "spacing", "list", "link")


def judge(text, looks, extra, r):
    """A list of what's wrong (empty: exactly right)."""
    if "error" in r:
        return ["error: " + r["error"]]
    bad = []
    if extra.get("plain"):
        return bad if r["calls"] is None else ["went to the tools"]
    if "drawing" in extra:
        got = [c["args"].get("subject", "") for c in r["calls"] or [] if c["name"] == "draw_picture"]
        if not any(extra["drawing"] in g.lower() for g in got):
            bad.append("no drawing asked for")
    if "done" in extra and extra["done"] not in r["done"]:
        bad.append("not done: " + extra["done"])
    if "new" in extra:
        if extra["new"] not in r["words"].lower():
            bad.append("words not changed as asked")
    elif r["words"].strip() != extra.get("words", text) and not any(l.get("list") for _, l in looks):
        bad.append("words changed")
    elif "words" in extra and r["words"] != extra["words"]:
        bad.append("list is wrong")
    # Each character's look, compared with what it should be.
    whole, look = "", []
    for run in r["runs"]:
        whole += run["text"]
        look += [run] * len(run["text"])
    base = {"font": "Helvetica", "size": "12"}
    want = [dict(base) for _ in whole]
    for words, change in looks:
        spots = [(0, len(whole))] if words is ALL else [m.span() for m in re.finditer(re.escape(words), whole, re.I)]
        if not spots:
            bad.append(f"{words!r} isn't there")
        for a, b in spots:
            for i in range(a, b):
                want[i].update(change)
    for i, ch in enumerate(whole):
        if ch.isspace() or ch in "\ufffc•" or ("list" in want[i] and re.match(r"[\d.]", ch)):
            continue
        for k in LOOKS:
            if look[i].get(k) != want[i].get(k):
                bad.append(f"{k} is {look[i].get(k)} not {want[i].get(k)} at {whole[max(0, i - 3):i + 12]!r}")
                return bad
    return bad


def main():
    a = sys.argv[1:]
    server = []
    if "--" in a:
        server = a[a.index("--") + 1:]; a = a[:a.index("--")]
    def opt(n, d):
        return a[a.index(n) + 1] if n in a else d
    runs, only, rows = int(opt("--runs", 1)), opt("--only", None), []
    for group, text, request, looks, extra in CASES:
        if only and group not in only.split(","):
            continue
        for _ in range(runs):
            cmd = [a[0], "--ai-format", server[0], server[1], request, *server[2:]] if server else [a[0], "--format", request] + (["--plain"] if "--plain" in a else [])
            p = subprocess.run(cmd, input=text, capture_output=True, text=True, timeout=600)
            try:
                r = json.loads(p.stdout.strip().splitlines()[-1])
            except (ValueError, IndexError):
                r = {"error": (p.stdout + p.stderr).strip()[-200:]}
            bad = judge(text, looks, extra, r)
            if r.get("note") == "needs a model":
                print(f"model       [{group}] {request!r}", flush=True)
                continue
            rows.append({"group": group, "request": request, "bad": bad, "result": r})
            calls = [(c["name"], c["args"]) for c in r.get("calls") or []]
            print(f"{'WRONG' if bad else 'right'} {'plain  ' if r.get('plain') else '%6.1fs' % r.get('seconds', 0)} [{group}] {request!r}" + (f"  {bad}  {calls} {r.get('note', '')}" if bad else ""), flush=True)
    for g in ("seen", "fresh", "unseen", "new", "last", "final"):
        n = [x for x in rows if x["group"] == g]
        if n:
            print(f"{g}: {sum(not x['bad'] for x in n)} of {len(n)} exactly right")
    if opt("--out", None):
        json.dump(rows, open(opt("--out", None), "w"), ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main()
