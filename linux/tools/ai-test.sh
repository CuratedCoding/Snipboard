#!/bin/bash
# The AI feature end to end, without any window: SnipBoard's hidden --ai-detect / --ai-ask modes against the pretend
# servers in tools/fake-ai.py (Ollama-like on 18434, vLLM-like on 18000). Run from the linux folder:
#   bash tools/ai-test.sh
set -u
BIN=${BIN:-target/release/snipboard}
T=$(mktemp -d)
export QT_QPA_PLATFORM=offscreen LANG=C.UTF-8 XDG_CONFIG_HOME="$T/config"
unset DISPLAY
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); echo "      out: $(head -c 400 "$T/out")"; echo "      err: $(tail -c 600 "$T/err")"; fi; }
python3 tools/fake-ai.py 18434 --engine ollama --log "$T/ollama.json" &
P1=$!
python3 tools/fake-ai.py 18000 --engine vllm --log "$T/vllm.json" &
P2=$!
trap 'kill $P1 $P2 2>/dev/null; rm -rf "$T"; wait 2>/dev/null' EXIT
sleep 1
ask() { echo "$TEXT" | timeout 40 $BIN --ai-ask "$@" >"$T/out" 2>"$T/err"; }
TEXT="hello world"

timeout 20 $BIN --ai-detect localhost:18434 >"$T/out" 2>"$T/err"
check "detects Ollama and lists its models" "grep -q '\"engine\":\"ollama\"' $T/out && grep -q 'fake-model' $T/out && grep -q 'Found Ollama 0.12.0-fake with 12 models' $T/out"
timeout 20 $BIN --ai-detect http://127.0.0.1:18000/v1 >"$T/out" 2>"$T/err"
check "detects vLLM and its own off switch" "grep -q '\"engine\":\"vllm\"' $T/out && grep -q 'enable_thinking' $T/out"
timeout 20 $BIN --ai-detect localhost:18999 >"$T/out" 2>"$T/err"
check "nothing at an address is said plainly" "grep -q 'Nothing is answering at localhost:18999' $T/out"

ask localhost:18434 fake-model "shout" --engine ollama --thinking off
check "Ollama: the answer comes back, cleaned" "grep -qx 'RESULT(shout): hello world' $T/out"
check "Ollama: thinking off sends think:false to /api/chat" "grep -q '\"path\": \"/api/chat\"' $T/ollama.json && grep -q '\"think\": false' $T/ollama.json"
check "progress was reported while writing" "grep -q 'writing' $T/err"
ask localhost:18434 fake-model "shout" --engine ollama --thinking on
check "Ollama: thinking on sends think:true and the thinking stays out of the answer" "grep -q '\"think\": true' $T/ollama.json && grep -qx 'RESULT(shout): hello world' $T/out && grep -q 'thinking' $T/err"
ask localhost:18000 fake-model "shout" --engine vllm --thinking off
check "vLLM: thinking off sends chat_template_kwargs.enable_thinking=false" "grep -q '\"enable_thinking\": false' $T/vllm.json && grep -qx 'RESULT(shout): hello world' $T/out"
check "vLLM: a temperature, top_p, top_k and an output limit are sent" "grep -q '\"temperature\": 0.3' $T/vllm.json && grep -q '\"top_p\": 0.9' $T/vllm.json && grep -q '\"top_k\": 40' $T/vllm.json && grep -q '\"max_tokens\": 1024' $T/vllm.json"
ask localhost:18000 fake-model "shout" --engine lmstudio --thinking off
check "LM Studio: thinking off sends reasoning_effort none, and no thinking comes" "grep -q '\"reasoning_effort\": \"none\"' $T/vllm.json && ! grep -q chat_template_kwargs $T/vllm.json && ! grep -q thinking: $T/err && grep -qx 'RESULT(shout): hello world' $T/out"
ask localhost:18434 fake-model "shout" --engine ollama --thinking off --temperature 0.1
check "Ollama: the action's temperature and an output limit go in options" "grep -q '\"temperature\": 0.1' $T/ollama.json && grep -q '\"num_predict\": 1024' $T/ollama.json"
ask localhost:18000 think-tags "shout" --engine vllm --thinking default
check "<think> blocks are removed from the answer" "grep -qx 'RESULT(shout): hello world' $T/out && ! grep -q 'Planning' $T/out"
ask localhost:18000 fake-model "shout" --engine vllm --thinking off --prompt-switch /no_think
check "a model family's prompt switch is added to the message" "grep -q 'no_think' $T/vllm.json"
ask localhost:18434 slow-first "shout" --engine ollama --first 2
check "no first reply within the limit: stopped, said plainly" "grep -q \"didn't start answering within 2 seconds\" $T/err"
ask localhost:18434 slow-first "shout" --engine ollama --first 0
check "\"No limit\" waits for a slow start" "grep -qx 'RESULT(shout): hello world' $T/out"
ask localhost:18434 goes-quiet "shout" --engine ollama --quiet 2
check "going quiet partway: stopped, said plainly" "grep -q 'went quiet for 2 seconds partway through its answer' $T/err"
ask localhost:18000 needs-key "shout" --engine vllm
check "a missing API key is said plainly" "grep -q 'wants an API key' $T/err"
TEXT="hello world" SNIPBOARD_AI_KEY=secret-key ask localhost:18000 needs-key "shout" --engine vllm
check "the API key is sent" "grep -qx 'RESULT(shout): hello world' $T/out && grep -q 'Bearer secret-key' $T/vllm.json"
ask localhost:18000 strict "shout" --engine vllm --thinking off
check "a refused thinking switch: sent again without it, and said so" "grep -qx 'RESULT(shout): hello world' $T/out && grep -q \"didn't accept the thinking switch, so it was sent without it\" $T/err && ! grep -q chat_template_kwargs $T/vllm.json"
ask localhost:18000 no-sampling "shout" --engine openai --thinking default
check "refused sampling settings: sent again without them" "grep -qx 'RESULT(shout): hello world' $T/out && ! grep -q temperature $T/vllm.json"
ask localhost:18434 no-such-model "shout" --engine ollama
check "a missing model is said plainly" "grep -q \"doesn't have the model\" $T/err"
ask localhost:18999 fake-model "shout" --engine ollama
check "an unreachable model is said plainly" "grep -q \"can't be reached\" $T/err"
timeout 30 $BIN --ai-ask localhost:18434 fake-model --test --engine ollama --thinking off >"$T/out" 2>"$T/err" </dev/null
check "Test: works, with thinking off, and shows the switch matters" "grep -q 'It works. Ollama answered in' $T/err && grep -q 'with thinking off' $T/err && grep -q 'Without the switch this model thinks before answering' $T/err && grep -q 'Its rewrite: “RESULT(Make it more formal)' $T/err"
timeout 30 $BIN --ai-ask localhost:18434 never-thinks --test --engine ollama --thinking off >"$T/out" 2>"$T/err" </dev/null
check "Test: says when a model doesn't think anyway" "grep -q \"This model doesn't think on its own\" $T/err"
timeout 30 $BIN --ai-ask localhost:18000 fake-model --test --engine vllm --thinking off --switch '{}' >"$T/out" 2>"$T/err" </dev/null
check "Test: says when thinking happened even though it's Off" "grep -q \"so the off switch didn't work for this model\" $T/err"


# The writing tools, pictures and the picture server.
export SNIPBOARD_FONTS="Georgia,Liberation Sans"
fmt() { echo "$TEXT" | timeout 40 $BIN --ai-format "$@" >"$T/out" 2>"$T/err"; }
j() { python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); sys.exit(not eval(sys.argv[2]))' "$T/out" "$1" 2>>"$T/err"; }
for e in ollama:18434 vllm:18000; do
    rm -f "$T/${e%:*}.json"
    fmt "localhost:${e#*:}" tool-user "Make it Georgia but the end bold" --engine "${e%:*}"
    check "${e%:*}: a model's tool calls are carried out on the text" "j '[(x[\"text\"], x[\"font\"], x.get(\"bold\")) for x in r[\"runs\"]] == [(\"hello \", \"Georgia\", None), (\"world\", \"Georgia\", \"yes\")] and len(r[\"calls\"]) == 2' && grep -q set_highlight $T/${e%:*}.json"
done
fmt localhost:18000 nobody-home "Make it Georgia, and underline world"
check "a plainly worded request needs no model" "j 'r[\"plain\"] and r[\"runs\"][-1][\"underline\"] == \"yes\" and r[\"runs\"][0][\"font\"] == \"Georgia\"'"
fmt localhost:18000 no-tools "Make it bolder than usual" --engine vllm
check "a server that refuses tools gives new words, and it's said" "j 'r[\"words\"].startswith(\"RESULT(Make it bolder\") and \"use formatting tools, so only the words could change\" in r[\"note\"]'"
fmt localhost:18000 fake-model "Make it bolder than usual" --engine vllm
check "a model that answers with words instead of tools: said" "j 'r[\"words\"].startswith(\"RESULT(\") and \"instead of using the formatting tools\" in r[\"note\"]'"
fmt localhost:18000 no-tools "Make it shorter and centre it" --engine vllm
check "new words from the model, the look from SnipBoard" "j 'r[\"words\"].startswith(\"RESULT(Make it shorter)\") and r[\"runs\"][0][\"align\"] == \"center\"'"
fmt localhost:18000 fake-model "Make it shorter" --engine vllm
check "an ordinary request doesn't get the tools" "j 'r[\"calls\"] is None and r[\"words\"].startswith(\"RESULT(Make it shorter)\")' && ! grep -q set_highlight $T/vllm.json"
for m in flux fussy by-address; do
    fmt localhost:18000 fake-model "Add a picture of a lighthouse" --engine vllm --pictures http://127.0.0.1:18000/v1 $m
    check "picture server ($m): the picture is on the tile" "j 'r[\"done\"] == [\"picture\"] and r[\"runs\"][-1][\"picture\"] == \"yes\" and r[\"words\"] == \"hello world\"'"
done
fmt localhost:18000 fake-model "Draw a picture for this" --engine vllm --pictures http://127.0.0.1:18000/v1 flux
check "\"for this\": the picture is of what the tile says" "j 'r[\"done\"] == [\"picture\"]' && grep -q 'goes with this text: hello world' $T/vllm.json"
fmt localhost:18000 tool-user "Put a fitting lighthouse picture beside it, nicely" --engine vllm --pictures http://127.0.0.1:18000/v1 flux
check "a picture the model asks for comes from the picture server" "j '\"picture\" in r[\"done\"]'"
fmt localhost:18000 fake-model "Add a picture of a lighthouse" --engine vllm --pictures http://127.0.0.1:18999/v1 flux
check "an unreachable picture server is said plainly" "grep -q 'Nothing is answering at 127.0.0.1:18999' $T/err"
fmt localhost:18000 draws "Draw a lighthouse" --engine vllm
check "without one, a model's line drawing lands on the tile" "j 'r[\"done\"] == [\"picture\"] and r[\"runs\"][-1][\"picture\"] == \"yes\"'"
fmt localhost:18000 tool-user "Add a picture of a lighthouse" --engine vllm
check "without one, a model that can't draw is said plainly" "grep -q \"couldn't draw a lighthouse. Try something simpler, or add a picture server\" $T/err"
fmt builtin qwen3-1.7b "Draw a lighthouse"
check "the built-in models aren't asked to draw" "grep -q \"The built-in models can't draw. Add a picture server\" $T/err"
fmt builtin qwen3.5-0.8b "Make the title a bit fancier with a nice font"
check "the small built-in model isn't given the tools" "grep -q 'can only do plainly worded changes' $T/err"
python3 -c 'import sys, urllib.request as u; open(sys.argv[1], "wb").write(u.urlopen("http://127.0.0.1:18000/picture.png").read())' "$T/p.png"
TEXT="Opening hours 9 to 5" ask localhost:18000 fake-model "When does it open?" --engine vllm --picture "$T/p.png"
check "a picture tile: a model without eyes gets the text read from it" "grep -q 'RESULT(When does it open?): Opening hours 9 to 5' $T/out && grep -q 'read from the picture' $T/vllm.json && ! grep -q image_url $T/vllm.json"
TEXT="" ask localhost:18000 fake-model "What is it?" --engine vllm --picture "$T/p.png"
check "a picture without text, and no model that sees: said plainly" "grep -q 'No text was found in this picture. To ask about what it shows' $T/err"

echo "$pass passed, $fail failed."
[ "$fail" = 0 ]
