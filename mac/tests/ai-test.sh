#!/bin/bash
# The Intel version's AI features end to end, without any window: SnipBoard's hidden --ai-detect / --ai-ask modes
# against the pretend servers in fake-ai.py (Ollama-like on 18434, vLLM-like on 18000).
# On an Intel Mac, from the mac folder:   bash tests/ai-test.sh
# On an Apple chip, the AI code has to be switched on first:
#   swift build -c release --scratch-path .build-ai -Xswiftc -DMODEL_AI
#   BIN="$(swift build -c release --scratch-path .build-ai --show-bin-path)/SnipBoard" bash tests/ai-test.sh
set -u
cd "$(dirname "$0")/.."
BIN=${BIN:-.build/release/SnipBoard}
T=$(mktemp -d)
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); echo "      out: $(head -c 400 "$T/out")"; echo "      err: $(tail -c 600 "$T/err")"; fi; }
python3 tests/fake-ai.py 18434 --engine ollama --log "$T/ollama.json" &
P1=$!
python3 tests/fake-ai.py 18000 --engine vllm --log "$T/vllm.json" &
P2=$!
trap 'kill $P1 $P2 2>/dev/null; rm -rf "$T"; wait 2>/dev/null' EXIT
sleep 1
ask() { echo "$TEXT" | "$BIN" --ai-folder "$T/ai" --ai-ask "$@" >"$T/out" 2>"$T/err"; }
TEXT="hello world"

"$BIN" --ai-folder "$T/ai" --ai-detect localhost:18434 >"$T/out" 2>"$T/err"
check "detects Ollama and lists its models" "grep -q 'engine=ollama' $T/out && grep -q 'fake-model' $T/out && grep -q 'Found Ollama 0.12.0-fake with 11 models' $T/out"
"$BIN" --ai-folder "$T/ai" --ai-detect http://127.0.0.1:18000/v1 >"$T/out" 2>"$T/err"
check "detects vLLM" "grep -q 'engine=vllm' $T/out"
"$BIN" --ai-folder "$T/ai" --ai-detect localhost:18999 >"$T/out" 2>"$T/err"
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
check "an unreachable model is said plainly" "grep -q \"Nothing is answering at localhost:18999\" $T/err"
ask localhost:18999 fake-model "shout" --engine ollama --backup localhost:18434 fake-model
check "a backup stands in, and it's said" "grep -qx 'RESULT(shout): hello world' $T/out && grep -q 'used, so' $T/err"
"$BIN" --ai-folder "$T/ai" --ai-ask localhost:18434 fake-model --test --engine ollama --thinking off >"$T/out" 2>"$T/err" </dev/null
check "Test: works, with thinking off, and shows the switch matters" "grep -q 'It works. Ollama answered in' $T/err && grep -q 'with thinking off' $T/err && grep -q 'Without the switch this model thinks before answering' $T/err && grep -q 'Its rewrite: “RESULT(Make it more formal)' $T/err"
"$BIN" --ai-folder "$T/ai" --ai-ask localhost:18434 never-thinks --test --engine ollama --thinking off >"$T/out" 2>"$T/err" </dev/null
check "Test: says when a model doesn't think anyway" "grep -q \"This model doesn't think on its own\" $T/err"
"$BIN" --ai-folder "$T/ai" --ai-ask localhost:18000 fake-model --test --engine vllm --thinking off --switch '{}' >"$T/out" 2>"$T/err" </dev/null
check "Test: says when thinking happened even though it's Off" "grep -q \"so the off switch didn't work for this model\" $T/err"

for s in "18434 ollama" "18000 vllm"; do set -- $s
    echo "hello world" | "$BIN" --ai-folder "$T/ai" --ai-format localhost:$1 tool-user "Make it Georgia but the end bold" --engine $2 >"$T/out" 2>"$T/err"
    check "the writing tools work ($2)" "grep -q 'Georgia' $T/out && python3 -c \"import json;r=json.load(open('$T/out'))['runs'];assert [(x['text'],x['font'],x.get('bold')) for x in r]==[('hello ','Georgia',None),('world','Georgia','yes')],r\""
done
echo "hello world" | "$BIN" --ai-folder "$T/ai" --ai-format localhost:18000 no-tools "Make it bolder than usual" --engine vllm >"$T/out" 2>"$T/err"
check "a model without tools: only the words change, and it's said" "grep -q 'formatting tools, so only the words could change' $T/out && grep -q 'RESULT(Make it bolder than usual)' $T/out"

echo "hello world" | "$BIN" --ai-folder "$T/ai" --ai-format localhost:18000 no-tools "Make it shorter and centre it" --engine vllm >"$T/out" 2>"$T/err"
check "rewriting by the model, then a look by SnipBoard" "grep -q 'RESULT(Make it shorter): hello world' $T/out && grep -q '\"align\":\"center\"' $T/out"
for m in flux fussy by-address; do
    echo "hello world" | "$BIN" --ai-folder "$T/ai" --ai-format localhost:18000 tool-user "Add a picture of a lighthouse" --engine vllm --pictures http://127.0.0.1:18000/v1 $m >"$T/out" 2>"$T/err"
    check "a new picture from a picture server ($m)" "grep -q '\"done\":\[\"picture\"\]' $T/out && grep -q 'hello world' $T/out"
done
echo "hello world" | "$BIN" --ai-folder "$T/ai" --ai-format localhost:18000 tool-user "Add a picture of a lighthouse" --engine vllm --pictures http://127.0.0.1:18999/v1 flux >"$T/out" 2>"$T/err"
check "an unreachable picture server is said plainly" "grep -q 'picture server at 127.0.0.1:18999' $T/err"

"$BIN" --ai-selftest >"$T/out" 2>"$T/err"
check "the rules on their own (--ai-selftest)" "grep -q ' 0 failed' $T/out"

echo "$pass passed, $fail failed."
[ "$fail" = 0 ]
