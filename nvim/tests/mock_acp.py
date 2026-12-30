#!/usr/bin/env python3
"""Minimal NDJSON ACP mock server for testing nvim/lua/plugins/{acp,agy}.lua."""
import json
import os
import sys
import time


def send(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def recv():
    line = sys.stdin.readline()
    if not line:
        return None
    line = line.strip()
    if not line:
        return {}
    return json.loads(line)


log_events = []


def load_store():
    path = os.environ.get("MOCK_ACP_STORE")
    if not path or not os.path.exists(path):
        return {"next_sess_id": 0, "sessions": {}}
    try:
        with open(path, "r", encoding="utf-8") as fh:
            data = json.load(fh)
            if isinstance(data, dict) and isinstance(data.get("sessions"), dict):
                return data
    except Exception:
        pass
    return {"next_sess_id": 0, "sessions": {}}


def save_store(data):
    path = os.environ.get("MOCK_ACP_STORE")
    if not path:
        return
    try:
        with open(path, "w", encoding="utf-8") as fh:
            json.dump(data, fh, ensure_ascii=False)
    except Exception:
        pass


def main():
    next_srv_id = 100
    store = load_store()
    next_sess_id = int(store.get("next_sess_id", 0))
    sessions_db = store.get("sessions", {})
    turn_counts = {sid: int(v.get("turns", 0)) for sid, v in sessions_db.items()}
    session_models = {sid: v.get("model", "gemini-4-neon-high") for sid, v in sessions_db.items()}
    current_model = "gemini-4-neon-high"

    def persist():
        store["next_sess_id"] = next_sess_id
        store["sessions"] = sessions_db
        save_store(store)
    available_models = [
        {"modelId": "gemini-4-neon-high", "name": "Gemini Neon (High)"},
        {"modelId": "gemini-pro-orchestrator-neon", "name": "Orchestrator (Neon)"},
        {"modelId": "gemini-helium-high", "name": "Gemini Helium (High)"},
        {"modelId": "gemini-helium-medium", "name": "Gemini Helium (Medium)"},
        {"modelId": "claude-opus-5-5-high", "name": "Claude Opus 5.5 (High)"},
    ]
    valid_model_ids = {m["modelId"] for m in available_models}
    while True:
        msg = recv()
        if msg is None:
            break
        if not msg:
            continue

        method = msg.get("method")
        mid = msg.get("id")
        params = msg.get("params") or {}

        if method == "initialize":
            send({
                "jsonrpc": "2.0",
                "id": mid,
                "result": {
                    "protocolVersion": 1,
                    "agentCapabilities": {
                        "loadSession": True,
                        "sessionCapabilities": {
                            "resume": {},
                            "load": {},
                            "list": {},
                            "fork": {},
                            "close": {},
                        },
                    },
                    "agentInfo": {"name": "Mock ACP Server", "version": "0.0.1"},
                },
            })
        elif method == "session/new":
            next_sess_id += 1
            sid = f"mock-sess-{next_sess_id}"
            turn_counts[sid] = 0
            session_models[sid] = current_model
            sessions_db[sid] = {
                "cwd": params.get("cwd", ""),
                "title": f"Mock {sid}",
                "model": current_model,
                "turns": 0,
                "updatedAt": "2026-12-21T12:00:00Z",
                "messages": [],
            }
            persist()
            send({
                "jsonrpc": "2.0",
                "id": mid,
                "result": {
                    "sessionId": sid,
                    "models": {
                        "currentModelId": current_model,
                        "availableModels": available_models,
                    },
                },
            })
            send({
                "jsonrpc": "2.0",
                "method": "session/update",
                "params": {
                    "sessionId": sid,
                    "update": {
                        "sessionUpdate": "available_commands_update",
                        "availableCommands": [
                            {"name": "compact", "description": "Compact the conversation now."}
                        ],
                    },
                },
            })
        elif method == "session/resume":
            sid = params.get("sessionId")
            if sid not in sessions_db:
                send({
                    "jsonrpc": "2.0",
                    "id": mid,
                    "error": {"code": -32002, "message": f"Session not found: {sid}"},
                })
            else:
                turn_counts[sid] = int(sessions_db[sid].get("turns", 0))
                sm = sessions_db[sid].get("model", current_model)
                session_models[sid] = sm
                send({
                    "jsonrpc": "2.0",
                    "id": mid,
                    "result": {
                        "sessionId": sid,
                        "models": {
                            "currentModelId": sm,
                            "availableModels": available_models,
                        },
                    },
                })
        elif method == "session/load":
            sid = params.get("sessionId")
            if sid not in sessions_db:
                send({
                    "jsonrpc": "2.0",
                    "id": mid,
                    "error": {"code": -32002, "message": f"Session not found: {sid}"},
                })
            else:
                srec = sessions_db[sid]
                turn_counts[sid] = int(srec.get("turns", 0))
                sm = srec.get("model", current_model)
                session_models[sid] = sm
                for m in srec.get("messages", []):
                    upd_kind = "user_message_chunk" if m.get("role") == "user" else "agent_message_chunk"
                    send({
                        "jsonrpc": "2.0",
                        "method": "session/update",
                        "params": {
                            "sessionId": sid,
                            "update": {
                                "sessionUpdate": upd_kind,
                                "content": {"type": "text", "text": m.get("text", "")},
                            },
                        },
                    })
                send({
                    "jsonrpc": "2.0",
                    "id": mid,
                    "result": {
                        "sessionId": sid,
                        "models": {
                            "currentModelId": sm,
                            "availableModels": available_models,
                        },
                    },
                })
        elif method == "session/list":
            want_cwd = params.get("cwd")
            items = []
            for sid, srec in sessions_db.items():
                if not want_cwd or srec.get("cwd") == want_cwd:
                    items.append({
                        "sessionId": sid,
                        "cwd": srec.get("cwd", ""),
                        "title": srec.get("title", sid),
                        "updatedAt": srec.get("updatedAt", ""),
                    })
            send({"jsonrpc": "2.0", "id": mid, "result": {"sessions": items}})
        elif method == "session/fork":
            src_sid = params.get("sessionId")
            if src_sid not in sessions_db:
                send({
                    "jsonrpc": "2.0",
                    "id": mid,
                    "error": {"code": -32002, "message": f"Session not found: {src_sid}"},
                })
            else:
                next_sess_id += 1
                new_sid = f"mock-sess-{next_sess_id}"
                src = sessions_db[src_sid]
                sessions_db[new_sid] = {
                    "cwd": params.get("cwd", src.get("cwd", "")),
                    "title": src.get("title", src_sid) + " (fork)",
                    "model": src.get("model", current_model),
                    "turns": int(src.get("turns", 0)),
                    "updatedAt": "2026-12-21T12:01:00Z",
                    "messages": list(src.get("messages", [])),
                }
                turn_counts[new_sid] = int(src.get("turns", 0))
                session_models[new_sid] = src.get("model", current_model)
                persist()
                send({
                    "jsonrpc": "2.0",
                    "id": mid,
                    "result": {
                        "sessionId": new_sid,
                        "models": {
                            "currentModelId": session_models[new_sid],
                            "availableModels": available_models,
                        },
                    },
                })
        elif method == "session/close":
            sid = params.get("sessionId")
            sessions_db.pop(sid, None)
            turn_counts.pop(sid, None)
            session_models.pop(sid, None)
            persist()
            send({"jsonrpc": "2.0", "id": mid, "result": {}})
        elif method == "session/set_model":
            model_id = params.get("modelId")
            target_sid = params.get("sessionId")
            if model_id not in valid_model_ids:
                send({
                    "jsonrpc": "2.0",
                    "id": mid,
                    "error": {"code": -32602, "message": f"Unknown model ID: {model_id}"},
                })
            else:
                if target_sid:
                    session_models[target_sid] = model_id
                    if target_sid in sessions_db:
                        sessions_db[target_sid]["model"] = model_id
                        persist()
                current_model = model_id
                send({"jsonrpc": "2.0", "id": mid, "result": {}})
                # Mirror real agy acp --stdio behavior: emit a config_option_update
                # carrying only base model families (fewer items than availableModels).
                send({
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": target_sid or "mock-sess-1",
                        "update": {
                            "sessionUpdate": "config_option_update",
                            "configOptions": [
                                {
                                    "id": "model",
                                    "category": "model",
                                    "currentValue": model_id.rsplit("-", 1)[0],
                                    "options": [
                                        {"value": "gemini-4-neon", "name": "Gemini Neon"},
                                        {"value": "gemini-helium", "name": "Gemini Helium"},
                                    ],
                                }
                            ],
                        },
                    },
                })
        elif method == "session/cancel":
            log_events.append("cancel:" + str(params.get("sessionId")))
        elif method == "session/prompt":
            sid = params.get("sessionId", "mock-sess-1")
            prompt_blocks = params.get("prompt") or []
            text = "".join(b.get("text", "") for b in prompt_blocks if isinstance(b, dict))

            if text.strip() == "/compact":
                send({"jsonrpc": "2.0", "method": "session/update", "params": {
                    "sessionId": sid, "update": {"sessionUpdate": "usage_update", "used": 8000, "size": 200000}}})
                send({"jsonrpc": "2.0", "method": "session/update", "params": {
                    "sessionId": sid, "update": {"sessionUpdate": "agent_message_chunk",
                                                 "content": {"type": "text", "text": "Compacted summary: preserved key decisions."}}}})
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})
                continue

            if "TRIGGER_SAFE_EXEC" in text or "TRIGGER_RISKY_EXEC" in text:
                next_srv_id += 1
                perm_id = next_srv_id
                cmd_str = "rm -rf build" if "TRIGGER_RISKY_EXEC" in text else "odin test ."
                label = "Risky exec" if "TRIGGER_RISKY_EXEC" in text else "Safe exec"
                send({
                    "jsonrpc": "2.0",
                    "id": perm_id,
                    "method": "session/request_permission",
                    "params": {
                        "sessionId": sid,
                        "toolCall": {
                            "kind": "execute",
                            "title": cmd_str,
                            "rawInput": {"CommandLine": cmd_str},
                        },
                        "options": [
                            {"optionId": "allow_always", "kind": "allow_always", "name": "Always"},
                            {"optionId": "allow_once", "kind": "allow_once", "name": "Allow once"},
                            {"optionId": "reject_once", "kind": "reject_once", "name": "Reject"},
                        ],
                    },
                })
                perm_resp = recv()
                assert perm_resp and perm_resp.get("id") == perm_id
                opt = perm_resp.get("result", {}).get("outcome", {}).get("optionId", "")
                if opt in ("allow_once", "allow_always"):
                    send({
                        "jsonrpc": "2.0",
                        "method": "session/update",
                        "params": {
                            "sessionId": sid,
                            "update": {
                                "sessionUpdate": "agent_message_chunk",
                                "content": {"type": "text", "text": f"{label} approved ({opt})"},
                            },
                        },
                    })
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})
                continue

            if "TRIGGER_AGENT_EDIT" in text or "TRIGGER_OUTSIDE_EDIT" in text:
                next_srv_id += 1
                perm_id = next_srv_id
                cwd = sessions_db.get(sid, {}).get("cwd", "/tmp")
                target_path = "/etc/hosts" if "TRIGGER_OUTSIDE_EDIT" in text else os.path.join(cwd, "bsp", "bsp.odin")
                send({
                    "jsonrpc": "2.0",
                    "id": perm_id,
                    "method": "session/request_permission",
                    "params": {
                        "sessionId": sid,
                        "toolCall": {
                            "kind": "edit",
                            "title": "Edit " + os.path.basename(target_path),
                            "locations": [{"path": target_path}],
                        },
                        "options": [
                            {"optionId": "allow_always", "kind": "allow_always", "name": "Always"},
                            {"optionId": "allow_once", "kind": "allow_once", "name": "Allow once"},
                            {"optionId": "reject_once", "kind": "reject_once", "name": "Reject"},
                        ],
                    },
                })
                perm_resp = recv()
                assert perm_resp and perm_resp.get("id") == perm_id
                opt = perm_resp.get("result", {}).get("outcome", {}).get("optionId", "")
                if opt in ("allow_once", "allow_always"):
                    send({
                        "jsonrpc": "2.0",
                        "method": "session/update",
                        "params": {
                            "sessionId": sid,
                            "update": {
                                "sessionUpdate": "agent_message_chunk",
                                "content": {"type": "text", "text": f"Agent approved ({opt}) and edited {target_path}!"},
                            },
                        },
                    })
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})
                continue

            if "TRIGGER_REJECTED_EXEC" in text:
                next_srv_id += 1
                perm_id = next_srv_id
                send({
                    "jsonrpc": "2.0",
                    "id": perm_id,
                    "method": "session/request_permission",
                    "params": {
                        "sessionId": sid,
                        "toolCall": {"kind": "execute", "title": "Run shell command"},
                        "options": [
                            {"optionId": "allow_once", "kind": "allow_once", "name": "Allow"},
                            {"optionId": "reject_once", "kind": "reject_once", "name": "Reject"},
                        ],
                    },
                })
                perm_resp = recv()
                assert perm_resp and perm_resp.get("id") == perm_id
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})
                continue

            if "TRIGGER_EMPTY_REPLY" in text:
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})
                continue

            if "TRIGGER_CTX_OVERFLOW" in text:
                if "Compacted conversation summary" in text:
                    send({"jsonrpc": "2.0", "method": "session/update", "params": {
                        "sessionId": sid, "update": {"sessionUpdate": "usage_update", "used": 14000, "size": 200000}}})
                    send({"jsonrpc": "2.0", "method": "session/update", "params": {
                        "sessionId": sid, "update": {"sessionUpdate": "agent_message_chunk",
                                                     "content": {"type": "text", "text": "Recovered after auto-compact!"}}}})
                    send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})
                else:
                    send({"jsonrpc": "2.0", "id": mid, "error": {
                        "code": -32000,
                        "message": "Prompt exceeds maximum context length (200000 tokens)"
                    }})
                continue

            if "Question: TRIGGER_HIGH_CTX" in text:
                send({"jsonrpc": "2.0", "method": "session/update", "params": {
                    "sessionId": sid, "update": {"sessionUpdate": "usage_update", "used": 186000, "size": 200000}}})
                send({"jsonrpc": "2.0", "method": "session/update", "params": {
                    "sessionId": sid, "update": {"sessionUpdate": "agent_message_chunk",
                                                 "content": {"type": "text", "text": "High context reply."}}}})
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})
                continue

            if "总结到目前为止的对话上下文" in text:
                send({"jsonrpc": "2.0", "method": "session/update", "params": {
                    "sessionId": sid, "update": {"sessionUpdate": "agent_message_chunk",
                                                 "content": {"type": "text", "text": "模型摘要：已保留核心结论与文件路径。"}}}})
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})
                continue

            if text.startswith("METRICS_TEST_"):
                if text.endswith("FIRST"):
                    time.sleep(0.04)
                    for session, counts in [(sid, {"inputTokens": 101, "cachedReadTokens": 52}),
                                            ("unrelated", {"inputTokens": 999})]:
                        send({"jsonrpc": "2.0", "method": "session/update", "params": {
                            "sessionId": session, "update": {"sessionUpdate": "usage_update", "usage": counts}}})
                    send({"jsonrpc": "2.0", "method": "session/update", "params": {
                        "sessionId": sid, "update": {"sessionUpdate": "agent_thought_chunk", "content": "thinking"}}})
                    time.sleep(0.02)
                    result = {"usage": {"inputTokens": 102, "outputTokens": 3}}
                else:
                    send({"jsonrpc": "2.0", "method": "session/update", "params": {
                        "sessionId": sid, "update": {"sessionUpdate": "usage_update", "used": 512, "size": 1024}}})
                    result = {}
                send({"jsonrpc": "2.0", "id": mid, "result": dict(result, stopReason="end_turn")})
                continue

            # Exercise bidirectional fs/read_text_file and session/request_permission on analysis prompts.
            if "inline code reviewer" in text:
                next_srv_id += 1
                read_id = next_srv_id
                send({
                    "jsonrpc": "2.0",
                    "id": read_id,
                    "method": "fs/read_text_file",
                    "params": {"sessionId": sid, "path": "/tmp/mock_unsaved_test.c", "line": 1, "limit": 10},
                })
                read_resp = recv()
                assert read_resp and read_resp.get("id") == read_id

                next_srv_id += 1
                perm_id = next_srv_id
                send({
                    "jsonrpc": "2.0",
                    "id": perm_id,
                    "method": "session/request_permission",
                    "params": {
                        "sessionId": sid,
                        "options": [
                            {"optionId": "always", "kind": "allow_always", "name": "Always"},
                            {"optionId": "allow_once", "kind": "allow_once", "name": "Allow"},
                            {"optionId": "reject_once", "kind": "reject_once", "name": "Reject"},
                        ],
                    },
                })
                perm_resp = recv()
                assert perm_resp and perm_resp.get("id") == perm_id
                outcome = perm_resp.get("result", {}).get("outcome", {})
                assert outcome.get("optionId") == "reject_once", f"unexpected perm outcome: {outcome}"

                unsaved_content = read_resp.get("result", {}).get("content", "")
                # Simulate a brief turn delay so the Neovim statusline spinner advances visibly.
                if "SLOW_SPINNER_TEST" in unsaved_content:
                    time.sleep(0.45)
                finding = [{
                    "line": 2,
                    "end_line": 2,
                    "severity": "warn",
                    "category": "bug",
                    "title": "除零风险",
                    "message": "unsaved=" + ("YES" if "UNSAVED_MARKER" in unsaved_content else "NO"),
                    "suggestion": "    if (b == 0) return 0;\n    return a / b;",
                }, {
                    "line": 3,
                    "end_line": 3,
                    "severity": "info",
                    "category": "refactor",
                    "title": "OK",
                    "message": "ok",
                }]
                payload = "```json\n" + json.dumps(finding, ensure_ascii=False) + "\n```"
                send({"jsonrpc": "2.0", "method": "session/update", "params": {
                    "sessionId": sid, "update": {"sessionUpdate": "usage_update",
                                                 "usage": {"inputTokens": 123, "cacheReadTokens": 0}}}})
                # Send using standard params.update shape
                send({
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": sid,
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "content": {"type": "text", "text": payload[:20]},
                        },
                    },
                })
                # Send second half using alternate params.sessionUpdate shape
                send({
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": sid,
                        "sessionUpdate": {
                            "type": "agent_message_chunk",
                            "content": payload[20:],
                        },
                    },
                })
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})

            elif "inkstone_silent_timeout_probe" in text:
                pass  # Intentionally stay silent to exercise session/prompt inactivity timeout.

            elif "refactoring assistant" in text:
                code = "```c\nint safe_div(int a, int b) {\n    return b == 0 ? 0 : a / b;\n}\n```"
                send({
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": sid,
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "content": {"type": "text", "text": code},
                        },
                    },
                })
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})

            elif "Inkstone Org report generator" in text:
                has_done = "Completed tasks:" in text
                report = (
                    "# 工作周报\n\n"
                    "## 已完成\n"
                    f"- 汇总完成任务（含任务输入={int(has_done)}）\n\n"
                    "## 投入明细\n"
                    "| 任务 | 状态 | 耗时 |\n"
                    "| --- | :---: | ---: |\n"
                    "| 核心重构 | 已完成 | 2h |\n"
                    "| bugfix | 进行中 | 30m |\n\n"
                    "## 进行中\n"
                    "- 持续推进 Inkstone Org 工作流\n"
                )
                send({
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": sid,
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "content": {"type": "text", "text": report},
                        },
                    },
                })
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})

            elif "Inkstone Org task breakdown" in text:
                subtasks = "```markdown\n- [ ] 梳理核心数据结构\n- [ ] 实现基础接口\n- [ ] 补充回归测试\n```"
                send({
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": sid,
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "content": {"type": "text", "text": subtasks},
                        },
                    },
                })
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})

            elif "Inkstone self-improvement diagnostic analyst" in text:
                # 1) Read-only tool permission MUST be allowed on feedback sessions
                next_srv_id += 1
                read_perm_id = next_srv_id
                send({
                    "jsonrpc": "2.0",
                    "id": read_perm_id,
                    "method": "session/request_permission",
                    "params": {
                        "sessionId": sid,
                        "toolCall": {"kind": "read", "locations": [{"path": "."}], "title": "Read Inkstone lua source"},
                        "options": [
                            {"optionId": "always", "kind": "allow_always", "name": "Always"},
                            {"optionId": "allow_once", "kind": "allow_once", "name": "Allow"},
                            {"optionId": "reject_once", "kind": "reject_once", "name": "Reject"},
                        ],
                    },
                })
                r_resp = recv()
                assert r_resp and r_resp.get("id") == read_perm_id
                r_out = r_resp.get("result", {}).get("outcome", {})
                assert r_out.get("optionId") == "allow_once", f"read tool must be allowed: {r_out}"

                # 2) Edit/mutating tool permission MUST be rejected on feedback sessions
                next_srv_id += 1
                edit_perm_id = next_srv_id
                send({
                    "jsonrpc": "2.0",
                    "id": edit_perm_id,
                    "method": "session/request_permission",
                    "params": {
                        "sessionId": sid,
                        "toolCall": {"kind": "edit", "title": "Modify FEEDBACK.md directly"},
                        "options": [
                            {"optionId": "always", "kind": "allow_always", "name": "Always"},
                            {"optionId": "allow_once", "kind": "allow_once", "name": "Allow"},
                            {"optionId": "reject_once", "kind": "reject_once", "name": "Reject"},
                        ],
                    },
                })
                e_resp = recv()
                assert e_resp and e_resp.get("id") == edit_perm_id
                e_out = e_resp.get("result", {}).get("outcome", {})
                assert e_out.get("optionId") == "reject_once", f"edit tool must be rejected: {e_out}"

                has_leader = "unmatched_leaders" in text and "<Space>zk" in text
                has_revert = "reverted" in text
                has_note = "光标跳转有点卡" in text
                insights = [
                    {
                        "kind": "bug",
                        "priority": "P0",
                        "module": "completion",
                        "title": "模拟补全弹窗异常",
                        "evidence": f"notify error logged; revert={int(has_revert)}",
                        "detail": "模拟检测到异常通知及回退反馈，需检查清理逻辑。",
                        "suggestion": "确保 textlock 回调内使用 close_win_safe。",
                    },
                    {
                        "kind": "improvement",
                        "priority": "P1",
                        "module": "keymaps",
                        "title": "优化误触快捷键提示",
                        "evidence": f"leader={int(has_leader)} note={int(has_note)}",
                        "detail": "用户多次触发未匹配 <Space> 组合且有体验笔记。",
                        "suggestion": "在速查表中补充常用组合或提供更短提示。",
                    },
                ]
                payload = "```json\n" + json.dumps(insights, ensure_ascii=False) + "\n```"
                send({
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": sid,
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "content": {"type": "text", "text": payload},
                        },
                    },
                })
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})

            elif "senior architecture & code reviewer" in text:
                # 1) Read-only tool permission MUST be allowed on review sessions
                next_srv_id += 1
                read_perm_id = next_srv_id
                send({
                    "jsonrpc": "2.0",
                    "id": read_perm_id,
                    "method": "session/request_permission",
                    "params": {
                        "sessionId": sid,
                        "toolCall": {"kind": "read", "locations": [{"path": "."}], "title": "Read related file"},
                        "options": [
                            {"optionId": "always", "kind": "allow_always", "name": "Always"},
                            {"optionId": "allow_once", "kind": "allow_once", "name": "Allow"},
                            {"optionId": "reject_once", "kind": "reject_once", "name": "Reject"},
                        ],
                    },
                })
                r_resp = recv()
                assert r_resp and r_resp.get("id") == read_perm_id
                r_out = r_resp.get("result", {}).get("outcome", {})
                assert r_out.get("optionId") == "allow_once", f"read tool must be allowed: {r_out}"

                # 2) Edit/mutating tool permission MUST be rejected even on review sessions
                next_srv_id += 1
                edit_perm_id = next_srv_id
                send({
                    "jsonrpc": "2.0",
                    "id": edit_perm_id,
                    "method": "session/request_permission",
                    "params": {
                        "sessionId": sid,
                        "toolCall": {"kind": "edit", "title": "Edit file"},
                        "options": [
                            {"optionId": "always", "kind": "allow_always", "name": "Always"},
                            {"optionId": "allow_once", "kind": "allow_once", "name": "Allow"},
                            {"optionId": "reject_once", "kind": "reject_once", "name": "Reject"},
                        ],
                    },
                })
                e_resp = recv()
                assert e_resp and e_resp.get("id") == edit_perm_id
                e_out = e_resp.get("result", {}).get("outcome", {})
                assert e_out.get("optionId") == "reject_once", f"edit tool must be rejected: {e_out}"

                has_rules = "Project Rules" in text
                has_map = "Repository Map" in text
                has_diff = "Git Diff:" in text
                findings = [
                    {
                        "file": "mock_unsaved_test.c",
                        "line": 1,
                        "end_line": 1,
                        "severity": "info",
                        "category": "refactor",
                        "title": "Primary file note",
                        "message": f"rules={int(has_rules)} map={int(has_map)} diff={int(has_diff)} read_ok=1 edit_blocked=1",
                    },
                    {
                        "file": "mock_other_file.c",
                        "line": 2,
                        "end_line": 2,
                        "severity": "warn",
                        "category": "bug",
                        "title": "Other file fix",
                        "message": "cross-file suggestion",
                        "suggestion": "    return x + 1;",
                    },
                ]
                payload = "```json\n" + json.dumps(findings, ensure_ascii=False) + "\n```"
                send({
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": sid,
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "content": {"type": "text", "text": payload},
                        },
                    },
                })
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})

            else:
                turn_counts[sid] = turn_counts.get(sid, 0) + 1
                tnum = turn_counts[sid]
                has_rules = "Project Rules" in text
                has_ctx = "Active Code" in text
                has_at = "Attached file" in text or "Repository map" in text or "Open buffers" in text
                has_recap = "Previous conversation summary" in text
                s_model = session_models.get(sid, current_model)
                chunks = [
                    "你好，",
                    f"这是流式回答（turn={tnum} sid={sid} model={s_model} rules={int(has_rules)} ctx={int(has_ctx)} at={int(has_at)} recap={int(has_recap)}）：",
                    "该函数存在除零风险。参考 /tmp/mock_other_file.c:2",
                ]
                if sid in sessions_db:
                    sessions_db[sid]["turns"] = tnum
                    q_line = text.split("Question:", 1)[-1].split("\n", 1)[0].strip() if "Question:" in text else text[:40]
                    sessions_db[sid].setdefault("messages", []).append({"role": "user", "text": q_line})
                    sessions_db[sid]["messages"].append({"role": "assistant", "text": "".join(chunks)})
                    persist()
                for chunk in chunks:
                    send({
                        "jsonrpc": "2.0",
                        "method": "session/update",
                        "params": {
                            "sessionId": sid,
                            "update": {
                                "sessionUpdate": "agent_message_chunk",
                                "content": {"type": "text", "text": chunk},
                            },
                        },
                    })
                send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn"}})
        elif method == "inkstone/test_never_replies":
            continue
        else:
            if mid is not None:
                send({
                    "jsonrpc": "2.0",
                    "id": mid,
                    "error": {"code": -32601, "message": "unknown method"},
                })


if __name__ == "__main__":
    main()
