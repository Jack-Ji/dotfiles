-- Minimal NDJSON ACP mock server (pure Lua, `nvim -l`, zero Python dependency).
-- Faithful cross-platform port of the legacy mock_acp.py.

local function send(obj)
  io.write(vim.json.encode(obj) .. "\n")
  io.flush()
end

local function recv()
  local line = io.read("*l")
  if not line then
    return nil
  end
  line = vim.trim((line:gsub("\r$", "")))
  if line == "" then
    return false
  end
  local ok, decoded = pcall(vim.json.decode, line)
  if not ok then
    error("mock_acp failed to decode JSON: " .. tostring(decoded) .. " line=" .. line)
  end
  return decoded
end

local function load_store()
  local path = vim.env.MOCK_ACP_STORE
  if not path or path == "" then
    return { next_sess_id = 0, sessions = {} }
  end
  local f = io.open(path, "rb")
  if not f then
    return { next_sess_id = 0, sessions = {} }
  end
  local raw = f:read("*a")
  f:close()
  if not raw or raw == "" then
    return { next_sess_id = 0, sessions = {} }
  end
  local ok, data = pcall(vim.json.decode, raw)
  if ok and type(data) == "table" and type(data.sessions) == "table" then
    return data
  end
  return { next_sess_id = 0, sessions = {} }
end

local function save_store(data)
  local path = vim.env.MOCK_ACP_STORE
  if not path or path == "" then
    return
  end
  local ok, encoded = pcall(vim.json.encode, data)
  if not ok then
    return
  end
  local f = io.open(path, "wb")
  if f then
    f:write(encoded)
    f:close()
  end
end

local function has_key(tbl, k)
  return type(tbl) == "table" and tbl[k] ~= nil
end

local function model_entry_list()
  return {
    { modelId = "gemini-4-neon-high", name = "Gemini Neon (High)" },
    { modelId = "gemini-pro-orchestrator-neon", name = "Orchestrator (Neon)" },
    { modelId = "gemini-helium-high", name = "Gemini Helium (High)" },
    { modelId = "gemini-helium-medium", name = "Gemini Helium (Medium)" },
    { modelId = "claude-opus-5-5-high", name = "Claude Opus 5.5 (High)" },
  }
end

local function main()
  local next_srv_id = 100
  local store = load_store()
  local next_sess_id = tonumber(store.next_sess_id) or 0
  local sessions_db = store.sessions or {}
  local turn_counts = {}
  local session_models = {}
  local current_model = "gemini-4-neon-high"
  for sid, v in pairs(sessions_db) do
    turn_counts[sid] = tonumber(v.turns) or 0
    session_models[sid] = (type(v.model) == "string" and v.model ~= "") and v.model or current_model
  end

  local available_models = model_entry_list()
  local valid_model_ids = {}
  for _, m in ipairs(available_models) do
    valid_model_ids[m.modelId] = true
  end

  local function persist()
    store.next_sess_id = next_sess_id
    store.sessions = sessions_db
    save_store(store)
  end

  local log_events = {}

  while true do
    local msg = recv()
    if msg == nil then
      break
    end
    if msg ~= false and type(msg) == "table" then
      local method = msg.method
      local mid = msg.id
      local params = type(msg.params) == "table" and msg.params or {}

      if method == "initialize" then
        send({
          jsonrpc = "2.0",
          id = mid,
          result = {
            protocolVersion = 1,
            agentCapabilities = {
              loadSession = true,
              sessionCapabilities = {
                resume = vim.empty_dict(),
                load = vim.empty_dict(),
                list = vim.empty_dict(),
                fork = vim.empty_dict(),
                close = vim.empty_dict(),
              },
            },
            agentInfo = { name = "Mock ACP Server", version = "0.0.1" },
          },
        })
      elseif method == "session/new" then
        next_sess_id = next_sess_id + 1
        local sid = "mock-sess-" .. next_sess_id
        turn_counts[sid] = 0
        session_models[sid] = current_model
        sessions_db[sid] = {
          cwd = params.cwd or "",
          title = "Mock " .. sid,
          model = current_model,
          turns = 0,
          updatedAt = "2026-12-21T12:00:00Z",
          messages = {},
        }
        persist()
        send({
          jsonrpc = "2.0",
          id = mid,
          result = {
            sessionId = sid,
            configOptions = { { id = "effort", category = "thought_level", currentValue = "high",
              options = { { value = "low" }, { value = "high" } } } },
            models = {
              currentModelId = current_model,
              availableModels = available_models,
            },
          },
        })
        send({
          jsonrpc = "2.0",
          method = "session/update",
          params = {
            sessionId = sid,
            update = {
              sessionUpdate = "available_commands_update",
              availableCommands = {
                { name = "compact", description = "Compact the conversation now." },
              },
            },
          },
        })
      elseif method == "session/resume" then
        local sid = params.sessionId
        if not sid or not has_key(sessions_db, sid) then
          send({
            jsonrpc = "2.0",
            id = mid,
            error = { code = -32002, message = "Session not found: " .. tostring(sid) },
          })
        else
          turn_counts[sid] = tonumber(sessions_db[sid].turns) or 0
          local sm = sessions_db[sid].model or current_model
          session_models[sid] = sm
          send({
            jsonrpc = "2.0",
            id = mid,
            result = {
              sessionId = sid,
              models = {
                currentModelId = sm,
                availableModels = available_models,
              },
            },
          })
        end
      elseif method == "session/load" then
        local sid = params.sessionId
        if not sid or not has_key(sessions_db, sid) then
          send({
            jsonrpc = "2.0",
            id = mid,
            error = { code = -32002, message = "Session not found: " .. tostring(sid) },
          })
        else
          local srec = sessions_db[sid]
          turn_counts[sid] = tonumber(srec.turns) or 0
          local sm = srec.model or current_model
          session_models[sid] = sm
          for _, m in ipairs(srec.messages or {}) do
            local upd_kind = (m.role == "user") and "user_message_chunk" or "agent_message_chunk"
            send({
              jsonrpc = "2.0",
              method = "session/update",
              params = {
                sessionId = sid,
                update = {
                  sessionUpdate = upd_kind,
                  content = { type = "text", text = m.text or "" },
                },
              },
            })
          end
          send({
            jsonrpc = "2.0",
            id = mid,
            result = {
              sessionId = sid,
              models = {
                currentModelId = sm,
                availableModels = available_models,
              },
            },
          })
        end
      elseif method == "session/list" then
        local want_cwd = params.cwd
        local items = {}
        for sid, srec in pairs(sessions_db) do
          if not want_cwd or want_cwd == "" or srec.cwd == want_cwd then
            items[#items + 1] = {
              sessionId = sid,
              cwd = srec.cwd or "",
              title = srec.title or sid,
              updatedAt = srec.updatedAt or "",
            }
          end
        end
        send({ jsonrpc = "2.0", id = mid, result = { sessions = items } })
      elseif method == "session/fork" then
        local src_sid = params.sessionId
        if not src_sid or not has_key(sessions_db, src_sid) then
          send({
            jsonrpc = "2.0",
            id = mid,
            error = { code = -32002, message = "Session not found: " .. tostring(src_sid) },
          })
        else
          next_sess_id = next_sess_id + 1
          local new_sid = "mock-sess-" .. next_sess_id
          local src = sessions_db[src_sid]
          local msgs_copy = {}
          for i, m in ipairs(src.messages or {}) do
            msgs_copy[i] = { role = m.role, text = m.text }
          end
          sessions_db[new_sid] = {
            cwd = params.cwd or src.cwd or "",
            title = (src.title or src_sid) .. " (fork)",
            model = src.model or current_model,
            turns = tonumber(src.turns) or 0,
            updatedAt = "2026-12-21T12:01:00Z",
            messages = msgs_copy,
          }
          turn_counts[new_sid] = tonumber(src.turns) or 0
          session_models[new_sid] = src.model or current_model
          persist()
          send({
            jsonrpc = "2.0",
            id = mid,
            result = {
              sessionId = new_sid,
              models = {
                currentModelId = session_models[new_sid],
                availableModels = available_models,
              },
            },
          })
        end
      elseif method == "session/close" then
        local sid = params.sessionId
        if sid then
          sessions_db[sid] = nil
          turn_counts[sid] = nil
          session_models[sid] = nil
          persist()
        end
        send({ jsonrpc = "2.0", id = mid, result = vim.empty_dict() })
      elseif method == "session/set_config_option" then
        assert(params.configId == "effort")
        sessions_db[params.sessionId].effort = params.value
        send({ jsonrpc = "2.0", id = mid, result = vim.empty_dict() })
      elseif method == "session/set_model" then
        local model_id = params.modelId
        local target_sid = params.sessionId
        if not model_id or not valid_model_ids[model_id] then
          send({
            jsonrpc = "2.0",
            id = mid,
            error = { code = -32602, message = "Unknown model ID: " .. tostring(model_id) },
          })
        else
          if target_sid and target_sid ~= "" then
            session_models[target_sid] = model_id
            if sessions_db[target_sid] then
              sessions_db[target_sid].model = model_id
              persist()
            end
          end
          current_model = model_id
          send({ jsonrpc = "2.0", id = mid, result = vim.empty_dict() })
          -- Mirror real agy acp --stdio: emit config_option_update with fewer base model families.
          local family = model_id:match("^(.*)%-[^%-]+$") or model_id
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = (target_sid and target_sid ~= "") and target_sid or "mock-sess-1",
              update = {
                sessionUpdate = "config_option_update",
                configOptions = {
                  {
                    id = "model",
                    category = "model",
                    currentValue = family,
                    options = {
                      { value = "gemini-4-neon", name = "Gemini Neon" },
                      { value = "gemini-helium", name = "Gemini Helium" },
                    },
                  },
                },
              },
            },
          })
        end
      elseif method == "session/cancel" then
        log_events[#log_events + 1] = "cancel:" .. tostring(params.sessionId)
      elseif method == "session/prompt" then
        local sid = params.sessionId or "mock-sess-1"
        local prompt_blocks = type(params.prompt) == "table" and params.prompt or {}
        local parts = {}
        for _, b in ipairs(prompt_blocks) do
          if type(b) == "table" and type(b.text) == "string" then
            parts[#parts + 1] = b.text
          end
        end
        local text = table.concat(parts, "")

        if text == "read effort" then
          send({ jsonrpc = "2.0", id = mid, result = { effort = sessions_db[sid].effort or "high" } })
        elseif vim.trim(text) == "/compact" then
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = sid,
              update = { sessionUpdate = "usage_update", used = 8000, size = 200000 },
            },
          })
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = sid,
              update = {
                sessionUpdate = "agent_message_chunk",
                content = { type = "text", text = "Compacted summary: preserved key decisions." },
              },
            },
          })
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        elseif text:find("TRIGGER_SAFE_EXEC", 1, true) or text:find("TRIGGER_RISKY_EXEC", 1, true) then
          next_srv_id = next_srv_id + 1
          local perm_id = next_srv_id
          local risky = text:find("TRIGGER_RISKY_EXEC", 1, true) ~= nil
          local cmd_str = risky and "rm -rf build" or "odin test ."
          local label = risky and "Risky exec" or "Safe exec"
          send({
            jsonrpc = "2.0",
            id = perm_id,
            method = "session/request_permission",
            params = {
              sessionId = sid,
              toolCall = {
                kind = "execute",
                title = cmd_str,
                rawInput = { CommandLine = cmd_str },
              },
              options = {
                { optionId = "allow_always", kind = "allow_always", name = "Always" },
                { optionId = "allow_once", kind = "allow_once", name = "Allow once" },
                { optionId = "reject_once", kind = "reject_once", name = "Reject" },
              },
            },
          })
          local perm_resp = recv()
          assert(type(perm_resp) == "table" and perm_resp.id == perm_id, "unexpected perm response id")
          local opt = (perm_resp.result and perm_resp.result.outcome and perm_resp.result.outcome.optionId) or ""
          if opt == "allow_once" or opt == "allow_always" then
            send({
              jsonrpc = "2.0",
              method = "session/update",
              params = {
                sessionId = sid,
                update = {
                  sessionUpdate = "agent_message_chunk",
                  content = { type = "text", text = string.format("%s approved (%s)", label, opt) },
                },
              },
            })
          end
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        elseif text:find("TRIGGER_AGENT_EDIT", 1, true) or text:find("TRIGGER_OUTSIDE_EDIT", 1, true) then
          next_srv_id = next_srv_id + 1
          local perm_id = next_srv_id
          local cwd = (sessions_db[sid] and sessions_db[sid].cwd) or "/tmp"
          local outside = text:find("TRIGGER_OUTSIDE_EDIT", 1, true) ~= nil
          local target_path = outside and "/etc/hosts" or vim.fs.joinpath(cwd, "bsp", "bsp.odin")
          local base = target_path:match("[^/\\]+$") or target_path
          send({
            jsonrpc = "2.0",
            id = perm_id,
            method = "session/request_permission",
            params = {
              sessionId = sid,
              toolCall = {
                kind = "edit",
                title = "Edit " .. base,
                locations = { { path = target_path } },
              },
              options = {
                { optionId = "allow_always", kind = "allow_always", name = "Always" },
                { optionId = "allow_once", kind = "allow_once", name = "Allow once" },
                { optionId = "reject_once", kind = "reject_once", name = "Reject" },
              },
            },
          })
          local perm_resp = recv()
          assert(type(perm_resp) == "table" and perm_resp.id == perm_id, "unexpected perm response id")
          local opt = (perm_resp.result and perm_resp.result.outcome and perm_resp.result.outcome.optionId) or ""
          if opt == "allow_once" or opt == "allow_always" then
            send({
              jsonrpc = "2.0",
              method = "session/update",
              params = {
                sessionId = sid,
                update = {
                  sessionUpdate = "agent_message_chunk",
                  content = {
                    type = "text",
                    text = string.format("Agent approved (%s) and edited %s!", opt, target_path),
                  },
                },
              },
            })
          end
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        elseif text:find("TRIGGER_REJECTED_EXEC", 1, true) then
          next_srv_id = next_srv_id + 1
          local perm_id = next_srv_id
          send({
            jsonrpc = "2.0",
            id = perm_id,
            method = "session/request_permission",
            params = {
              sessionId = sid,
              toolCall = { kind = "execute", title = "Run shell command" },
              options = {
                { optionId = "allow_once", kind = "allow_once", name = "Allow" },
                { optionId = "reject_once", kind = "reject_once", name = "Reject" },
              },
            },
          })
          local perm_resp = recv()
          assert(type(perm_resp) == "table" and perm_resp.id == perm_id, "unexpected perm response id")
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        elseif text:find("TRIGGER_EMPTY_REPLY", 1, true) then
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        elseif text:find("TRIGGER_CTX_OVERFLOW", 1, true) then
          if text:find("Compacted conversation summary", 1, true) then
            send({
              jsonrpc = "2.0",
              method = "session/update",
              params = {
                sessionId = sid,
                update = { sessionUpdate = "usage_update", used = 14000, size = 200000 },
              },
            })
            send({
              jsonrpc = "2.0",
              method = "session/update",
              params = {
                sessionId = sid,
                update = {
                  sessionUpdate = "agent_message_chunk",
                  content = { type = "text", text = "Recovered after auto-compact!" },
                },
              },
            })
            send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
          else
            send({
              jsonrpc = "2.0",
              id = mid,
              error = {
                code = -32000,
                message = "Prompt exceeds maximum context length (200000 tokens)",
              },
            })
          end
        elseif text:find("Question: TRIGGER_HIGH_CTX", 1, true) then
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = sid,
              update = { sessionUpdate = "usage_update", used = 186000, size = 200000 },
            },
          })
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = sid,
              update = {
                sessionUpdate = "agent_message_chunk",
                content = { type = "text", text = "High context reply." },
              },
            },
          })
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        elseif text:find("总结到目前为止的对话上下文", 1, true) then
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = sid,
              update = {
                sessionUpdate = "agent_message_chunk",
                content = { type = "text", text = "模型摘要：已保留核心结论与文件路径。" },
              },
            },
          })
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        elseif text:sub(1, 13) == "METRICS_TEST_" then
          local result
          if text:sub(-5) == "FIRST" then
            send({ jsonrpc = "2.0", method = "session/update", params = {
              sessionId = sid, update = { sessionUpdate = "agent_message_chunk", content = { text = "" } },
            } })
            vim.uv.sleep(40)
            for _, pair in ipairs({
              { sid, { inputTokens = 101, cachedReadTokens = 52 } },
              { "unrelated", { inputTokens = 999 } },
            }) do
              send({
                jsonrpc = "2.0",
                method = "session/update",
                params = {
                  sessionId = pair[1],
                  update = { sessionUpdate = "usage_update", usage = pair[2] },
                },
              })
            end
            send({
              jsonrpc = "2.0",
              method = "session/update",
              params = {
                sessionId = sid,
                update = { sessionUpdate = "agent_thought_chunk", content = "thinking" },
              },
            })
            vim.uv.sleep(20)
            result = { usage = { inputTokens = 102, outputTokens = 3 }, stopReason = "end_turn" }
          else
            send({
              jsonrpc = "2.0",
              method = "session/update",
              params = {
                sessionId = sid,
                update = { sessionUpdate = "usage_update", used = 512, size = 1024 },
              },
            })
            result = { stopReason = "end_turn" }
          end
          send({ jsonrpc = "2.0", id = mid, result = result })
        elseif text:find("inline code reviewer", 1, true) then
          next_srv_id = next_srv_id + 1
          local read_id = next_srv_id
          local read_path = text:match("File:%s*(.-)%s*%(filetype=") or "mock_unsaved_test.c"
          send({
            jsonrpc = "2.0",
            id = read_id,
            method = "fs/read_text_file",
            params = { sessionId = sid, path = read_path, line = 1, limit = 10 },
          })
          local read_resp = recv()
          assert(type(read_resp) == "table" and read_resp.id == read_id, "unexpected read response id")

          next_srv_id = next_srv_id + 1
          local perm_id = next_srv_id
          send({
            jsonrpc = "2.0",
            id = perm_id,
            method = "session/request_permission",
            params = {
              sessionId = sid,
              options = {
                { optionId = "always", kind = "allow_always", name = "Always" },
                { optionId = "allow_once", kind = "allow_once", name = "Allow" },
                { optionId = "reject_once", kind = "reject_once", name = "Reject" },
              },
            },
          })
          local perm_resp = recv()
          assert(type(perm_resp) == "table" and perm_resp.id == perm_id, "unexpected perm response id")
          local outcome = (perm_resp.result and perm_resp.result.outcome) or {}
          assert(outcome.optionId == "reject_once", "unexpected perm outcome: " .. tostring(outcome.optionId))

          local unsaved_content = (read_resp.result and read_resp.result.content) or ""
          if unsaved_content:find("SLOW_SPINNER_TEST", 1, true) then
            vim.uv.sleep(450)
          end
          local finding = {
            {
              line = 2,
              end_line = 2,
              severity = "warn",
              category = "bug",
              title = "除零风险",
              message = "unsaved=" .. (unsaved_content:find("UNSAVED_MARKER", 1, true) and "YES" or "NO"),
              suggestion = "    if (b == 0) return 0;\n    return a / b;",
            },
            {
              line = 3,
              end_line = 3,
              severity = "info",
              category = "refactor",
              title = "OK",
              message = "ok",
            },
          }
          local payload = "```json\n" .. vim.json.encode(finding) .. "\n```"
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = sid,
              update = {
                sessionUpdate = "usage_update",
                usage = { inputTokens = 123, cacheReadTokens = 0 },
              },
            },
          })
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = sid,
              update = {
                sessionUpdate = "agent_message_chunk",
                content = { type = "text", text = payload:sub(1, 20) },
              },
            },
          })
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = sid,
              sessionUpdate = {
                type = "agent_message_chunk",
                content = payload:sub(21),
              },
            },
          })
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        elseif text:find("inkstone_silent_timeout_probe", 1, true) then
          -- Intentionally stay silent to exercise session/prompt inactivity timeout.
        elseif text:find("refactoring assistant", 1, true) then
          local code = "```c\nint safe_div(int a, int b) {\n    return b == 0 ? 0 : a / b;\n}\n```"
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = sid,
              update = {
                sessionUpdate = "agent_message_chunk",
                content = { type = "text", text = code },
              },
            },
          })
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        elseif text:find("Inkstone Org report generator", 1, true) then
          local has_done = text:find("Completed tasks:", 1, true) ~= nil
          local report = table.concat({
            "# 工作周报",
            "",
            "## 已完成",
            string.format("- 汇总完成任务（含任务输入=%d）", has_done and 1 or 0),
            "",
            "## 投入明细",
            "| 任务 | 状态 | 耗时 |",
            "| --- | :---: | ---: |",
            "| 核心重构 | 已完成 | 2h |",
            "| bugfix | 进行中 | 30m |",
            "",
            "## 进行中",
            "- 持续推进 Inkstone Org 工作流",
            "",
          }, "\n")
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = sid,
              update = {
                sessionUpdate = "agent_message_chunk",
                content = { type = "text", text = report },
              },
            },
          })
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        elseif text:find("Inkstone Org task breakdown", 1, true) then
          local subtasks = "```markdown\n- [ ] 梳理核心数据结构\n- [ ] 实现基础接口\n- [ ] 补充回归测试\n```"
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = sid,
              update = {
                sessionUpdate = "agent_message_chunk",
                content = { type = "text", text = subtasks },
              },
            },
          })
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        elseif text:find("Inkstone self-improvement diagnostic analyst", 1, true) then
          next_srv_id = next_srv_id + 1
          local read_perm_id = next_srv_id
          send({
            jsonrpc = "2.0",
            id = read_perm_id,
            method = "session/request_permission",
            params = {
              sessionId = sid,
              toolCall = { kind = "read", locations = { { path = "." } }, title = "Read Inkstone lua source" },
              options = {
                { optionId = "always", kind = "allow_always", name = "Always" },
                { optionId = "allow_once", kind = "allow_once", name = "Allow" },
                { optionId = "reject_once", kind = "reject_once", name = "Reject" },
              },
            },
          })
          local r_resp = recv()
          assert(type(r_resp) == "table" and r_resp.id == read_perm_id, "unexpected read perm response")
          local r_out = (r_resp.result and r_resp.result.outcome) or {}
          assert(r_out.optionId == "allow_once", "read tool must be allowed: " .. tostring(r_out.optionId))

          next_srv_id = next_srv_id + 1
          local edit_perm_id = next_srv_id
          send({
            jsonrpc = "2.0",
            id = edit_perm_id,
            method = "session/request_permission",
            params = {
              sessionId = sid,
              toolCall = { kind = "edit", title = "Modify FEEDBACK.md directly" },
              options = {
                { optionId = "always", kind = "allow_always", name = "Always" },
                { optionId = "allow_once", kind = "allow_once", name = "Allow" },
                { optionId = "reject_once", kind = "reject_once", name = "Reject" },
              },
            },
          })
          local e_resp = recv()
          assert(type(e_resp) == "table" and e_resp.id == edit_perm_id, "unexpected edit perm response")
          local e_out = (e_resp.result and e_resp.result.outcome) or {}
          assert(e_out.optionId == "reject_once", "edit tool must be rejected: " .. tostring(e_out.optionId))

          local has_leader = text:find("unmatched_leaders", 1, true) ~= nil and text:find("<Space>zk", 1, true) ~= nil
          local has_revert = text:find("reverted", 1, true) ~= nil
          local has_note = text:find("光标跳转有点卡", 1, true) ~= nil
          local insights = {
            {
              kind = "bug",
              priority = "P0",
              module = "completion",
              title = "模拟补全弹窗异常",
              evidence = string.format("notify error logged; revert=%d", has_revert and 1 or 0),
              detail = "模拟检测到异常通知及回退反馈，需检查清理逻辑。",
              suggestion = "确保 textlock 回调内使用 close_win_safe。",
            },
            {
              kind = "improvement",
              priority = "P1",
              module = "keymaps",
              title = "优化误触快捷键提示",
              evidence = string.format("leader=%d note=%d", has_leader and 1 or 0, has_note and 1 or 0),
              detail = "用户多次触发未匹配 <Space> 组合且有体验笔记。",
              suggestion = "在速查表中补充常用组合或提供更短提示。",
            },
          }
          local payload = "```json\n" .. vim.json.encode(insights) .. "\n```"
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = sid,
              update = {
                sessionUpdate = "agent_message_chunk",
                content = { type = "text", text = payload },
              },
            },
          })
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        elseif text:find("senior architecture & code reviewer", 1, true) then
          next_srv_id = next_srv_id + 1
          local read_perm_id = next_srv_id
          send({
            jsonrpc = "2.0",
            id = read_perm_id,
            method = "session/request_permission",
            params = {
              sessionId = sid,
              toolCall = { kind = "read", locations = { { path = "." } }, title = "Read related file" },
              options = {
                { optionId = "always", kind = "allow_always", name = "Always" },
                { optionId = "allow_once", kind = "allow_once", name = "Allow" },
                { optionId = "reject_once", kind = "reject_once", name = "Reject" },
              },
            },
          })
          local r_resp = recv()
          assert(type(r_resp) == "table" and r_resp.id == read_perm_id, "unexpected read perm response")
          local r_out = (r_resp.result and r_resp.result.outcome) or {}
          assert(r_out.optionId == "allow_once", "read tool must be allowed: " .. tostring(r_out.optionId))

          next_srv_id = next_srv_id + 1
          local edit_perm_id = next_srv_id
          send({
            jsonrpc = "2.0",
            id = edit_perm_id,
            method = "session/request_permission",
            params = {
              sessionId = sid,
              toolCall = { kind = "edit", title = "Edit file" },
              options = {
                { optionId = "always", kind = "allow_always", name = "Always" },
                { optionId = "allow_once", kind = "allow_once", name = "Allow" },
                { optionId = "reject_once", kind = "reject_once", name = "Reject" },
              },
            },
          })
          local e_resp = recv()
          assert(type(e_resp) == "table" and e_resp.id == edit_perm_id, "unexpected edit perm response")
          local e_out = (e_resp.result and e_resp.result.outcome) or {}
          assert(e_out.optionId == "reject_once", "edit tool must be rejected: " .. tostring(e_out.optionId))

          local has_rules = text:find("Project Rules", 1, true) ~= nil
          local has_map = text:find("Repository Map", 1, true) ~= nil
          local has_diff = text:find("Git Diff:", 1, true) ~= nil
          local findings = {
            {
              file = "mock_unsaved_test.c",
              line = 1,
              end_line = 1,
              severity = "info",
              category = "refactor",
              title = "Primary file note",
              message = string.format(
                "rules=%d map=%d diff=%d read_ok=1 edit_blocked=1",
                has_rules and 1 or 0, has_map and 1 or 0, has_diff and 1 or 0
              ),
            },
            {
              file = "mock_other_file.c",
              line = 2,
              end_line = 2,
              severity = "warn",
              category = "bug",
              title = "Other file fix",
              message = "cross-file suggestion",
              suggestion = "    return x + 1;",
            },
          }
          local payload = "```json\n" .. vim.json.encode(findings) .. "\n```"
          send({
            jsonrpc = "2.0",
            method = "session/update",
            params = {
              sessionId = sid,
              update = {
                sessionUpdate = "agent_message_chunk",
                content = { type = "text", text = payload },
              },
            },
          })
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        else
          turn_counts[sid] = (turn_counts[sid] or 0) + 1
          local tnum = turn_counts[sid]
          local has_rules = text:find("Project Rules", 1, true) ~= nil
          local has_ctx = text:find("Active Code", 1, true) ~= nil
          local has_at = text:find("Attached file", 1, true) ~= nil
            or text:find("Repository map", 1, true) ~= nil
            or text:find("Open buffers", 1, true) ~= nil
          local has_recap = text:find("Previous conversation summary", 1, true) ~= nil
          local s_model = session_models[sid] or current_model
          local chunks = {
            "你好，",
            string.format(
              "这是流式回答（turn=%d sid=%s model=%s rules=%d ctx=%d at=%d recap=%d）：",
              tnum, sid, s_model,
              has_rules and 1 or 0, has_ctx and 1 or 0, has_at and 1 or 0, has_recap and 1 or 0
            ),
            "该函数存在除零风险。参考 mock_other_file.c:2",
          }
          if sessions_db[sid] then
            sessions_db[sid].turns = tnum
            local after_q = text:match("Question:(.*)$")
            local q_line = after_q and vim.trim(after_q:match("^([^\r\n]*)") or "") or text:sub(1, 40)
            sessions_db[sid].messages = sessions_db[sid].messages or {}
            sessions_db[sid].messages[#sessions_db[sid].messages + 1] = { role = "user", text = q_line }
            sessions_db[sid].messages[#sessions_db[sid].messages + 1] = { role = "assistant", text = table.concat(chunks, "") }
            persist()
          end
          for _, chunk in ipairs(chunks) do
            send({
              jsonrpc = "2.0",
              method = "session/update",
              params = {
                sessionId = sid,
                update = {
                  sessionUpdate = "agent_message_chunk",
                  content = { type = "text", text = chunk },
                },
              },
            })
          end
          send({ jsonrpc = "2.0", id = mid, result = { stopReason = "end_turn" } })
        end
      elseif method == "inkstone/test_never_replies" then
        -- Intentionally never reply.
      else
        if mid ~= nil then
          send({
            jsonrpc = "2.0",
            id = mid,
            error = { code = -32601, message = "unknown method" },
          })
        end
      end
    end
  end
end

main()
