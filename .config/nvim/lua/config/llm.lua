local ok, minuet = pcall(require, "minuet")
if not ok then
  return
end

-- =============================================================================
-- Copilot-style ghost text via milanglacier/minuet-ai.nvim
-- =============================================================================
-- Profiles (minuet "presets"). Pick the startup one with `default_profile`
-- below or $LLM_PROFILE. Switch at runtime with:
--   :LLMModel            (opens a picker)
--   :LLMModel anthropic  (switches directly; same as :Minuet change_preset anthropic)
--
-- Keys (insert mode, copilot.vim defaults):
--   <Tab>        accept suggestion (falls back to LuaSnip, then a literal Tab)
--   <C-]>        dismiss
--   <M-]> <M-[>  next / previous suggestion (also requests one manually)
--   <M-Right>    accept next word
--   <M-C-Right>  accept next line
--
-- API keys are read from env vars at request time: GEMINI_API_KEY,
-- ANTHROPIC_API_KEY, and optionally LOCAL_LLM_API_KEY.
-- =============================================================================


local function env_or(name, fallback)
  local val = os.getenv(name)
  if val and val ~= "" then
    return val
  end
  return fallback
end

local default_profile = env_or("LLM_PROFILE", "gemini")

-- -----------------------------------------------------------------------------
-- Extra prompt context for chat models: file path + related open buffers
-- -----------------------------------------------------------------------------
local related_max_files = 3
local related_max_chars_per_file = 2500
local related_max_total_chars = 6000

local function display_path(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return "[No Name]"
  end
  return vim.fn.fnamemodify(name, ":~:.")
end

-- Snippets from other listed buffers with the same filetype, most recently
-- used first (similar to Copilot's "neighboring tabs" context).
local function related_files_block()
  local bufnr = vim.api.nvim_get_current_buf()
  local filetype = vim.bo[bufnr].filetype
  if filetype == "" then
    return ""
  end

  local infos = vim.fn.getbufinfo({ buflisted = 1 })
  table.sort(infos, function(a, b)
    return a.lastused > b.lastused
  end)

  local parts, count, total = {}, 0, 0
  for _, info in ipairs(infos) do
    if count >= related_max_files or total >= related_max_total_chars then
      break
    end
    local b = info.bufnr
    if
      b ~= bufnr
      and info.loaded == 1
      and info.name ~= ""
      and vim.bo[b].buftype == ""
      and vim.bo[b].filetype == filetype
    then
      local budget = math.min(related_max_chars_per_file, related_max_total_chars - total)
      local text = table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n")
      if #text > budget then
        -- Cut at a line boundary so the model doesn't see half a line
        text = text:sub(1, budget):gsub("\n[^\n]*$", "") .. "\n..."
      end
      if text:match("%S") then
        table.insert(parts, string.format('<relatedFile path="%s">\n%s\n</relatedFile>', display_path(b), text))
        count = count + 1
        total = total + #text
      end
    end
  end

  if count == 0 then
    return ""
  end
  return "<relatedOpenFiles>\nReference only for names, types, and conventions. Do not complete these.\n"
    .. table.concat(parts, "\n")
    .. "\n</relatedOpenFiles>\n"
end

-- Wrap one of minuet's default chat inputs with the extra placeholders.
local function with_extra_context(base_chat_input)
  local chat_input = vim.deepcopy(base_chat_input)
  chat_input.template = "{{{file_path}}}\n{{{related_files}}}" .. chat_input.template
  chat_input.file_path = function()
    return "file: " .. display_path(0)
  end
  chat_input.related_files = function()
    local ok_block, block = pcall(related_files_block)
    return ok_block and block or ""
  end
  return chat_input
end

local mc = require("minuet.config")

-- -----------------------------------------------------------------------------
-- Profiles
-- -----------------------------------------------------------------------------
local profiles = {
  -- Google Gemini (AI Studio API key)
  gemini = {
    provider = "gemini",
    context_window = 16000,
    n_completions = 2,
    provider_options = {
      gemini = {
        model = "gemini-3.8-flash",
        api_key = "GEMINI_API_KEY",
        chat_input = with_extra_context(mc.default_chat_input_prefix_first),
        optional = {
          generationConfig = {
            maxOutputTokens = 256,
            -- 3.x models: keep thinking as low as this model allows ("minimal" unsupported)
            thinkingConfig = { thinkingLevel = "low" },
          },
        },
      },
    },
  },

  -- Anthropic Claude
  anthropic = {
    provider = "claude",
    context_window = 16000,
    n_completions = 2,
    provider_options = {
      claude = {
        model = "claude-haiku-5-5",
        api_key = "ANTHROPIC_API_KEY",
        max_tokens = 256,
        chat_input = with_extra_context(mc.default_chat_input),
        optional = {
          -- Haiku 5.5 thinks by default; disable it for latency
          thinking = { type = "disabled" },
        },
      },
    },
  },

  -- Self-hosted via Ollama (FIM model)
  ollama = {
    provider = "openai_fim_compatible",
    context_window = 4096,
    n_completions = 1,
    provider_options = {
      openai_fim_compatible = {
        name = "Ollama",
        -- Ollama ignores the key, but minuet needs a non-empty env var
        api_key = "TERM",
        end_point = env_or("OLLAMA_URL", "http://localhost:11434") .. "/v1/completions",
        model = "qwen2.5-coder:7b",
        -- Same as minuet's default; set explicitly so switching back from
        -- local_openai (which overrides the template) restores it.
        template = {
          prompt = mc.default_fim_template.prompt,
          suffix = mc.default_fim_template.suffix,
        },
        optional = { max_tokens = 128, top_p = 0.9 },
      },
    },
  },

  -- Self-hosted OpenAI-compatible server (llama.cpp llama-server, vLLM, etc.)
  -- Uses explicit Qwen2.5-coder FIM tokens since llama.cpp ignores `suffix`.
  local_openai = {
    provider = "openai_fim_compatible",
    context_window = 4096,
    n_completions = 1,
    provider_options = {
      openai_fim_compatible = {
        name = "Local",
        api_key = env_or("LOCAL_LLM_API_KEY", nil) and "LOCAL_LLM_API_KEY" or "TERM",
        end_point = env_or("LOCAL_LLM_URL", "http://localhost:8000") .. "/v1/completions",
        model = "qwen2.5-coder-7b",
        template = {
          prompt = function(context_before_cursor, context_after_cursor, _)
            return "<|fim_prefix|>"
              .. context_before_cursor
              .. "<|fim_suffix|>"
              .. context_after_cursor
              .. "<|fim_middle|>"
          end,
          suffix = false,
        },
        optional = { max_tokens = 128, top_p = 0.9 },
      },
    },
  },
}

local active_profile = profiles[default_profile] and default_profile or "gemini"

-- -----------------------------------------------------------------------------
-- Setup
-- -----------------------------------------------------------------------------
minuet.setup(vim.tbl_deep_extend("force", {
  virtualtext = {
    auto_trigger_ft = { "*" },
    keymap = {
      -- <Tab> accept is chained with LuaSnip below
      accept_word = "<M-Right>",
      accept_line = "<M-C-Right>",
      next = "<M-]>",
      prev = "<M-[>",
      dismiss = "<C-]>",
    },
  },
  request_timeout = 3,
  throttle = 1000,
  debounce = 300,
  notify = "warn",
  presets = profiles,
}, profiles[active_profile]))

-- init.vim maps <Tab> to LuaSnip after sourcing lua/config/*.lua, so register
-- the chained mapping on VimEnter: ghost text -> LuaSnip -> literal Tab.
local function map_tab()
  local vt = require("minuet.virtualtext").action
  local ls_ok, luasnip = pcall(require, "luasnip")
  vim.keymap.set("i", "<Tab>", function()
    if vt.is_visible() then
      vim.schedule(vt.accept)
      return ""
    elseif ls_ok and luasnip.expand_or_jumpable() then
      vim.schedule(function()
        luasnip.expand_or_jump()
      end)
      return ""
    end
    return "<Tab>"
  end, { expr = true, silent = true, desc = "Accept AI suggestion / LuaSnip / Tab" })
end

if vim.v.vim_did_enter == 1 then
  map_tab()
else
  vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = map_tab })
end

-- -----------------------------------------------------------------------------
-- :LLMModel [profile]
-- -----------------------------------------------------------------------------
local function profile_model(name)
  local p = profiles[name]
  local opts = p.provider_options[p.provider] or {}
  return opts.model or "?"
end

local function apply_profile(name)
  if not profiles[name] then
    vim.notify("[LLM] Unknown profile: " .. tostring(name), vim.log.levels.ERROR)
    return
  end
  minuet.change_preset(name)
  active_profile = name
end

vim.api.nvim_create_user_command("LLMModel", function(opts)
  if opts.args ~= "" then
    apply_profile(opts.args)
    return
  end

  local names = vim.tbl_keys(profiles)
  table.sort(names)
  vim.ui.select(names, {
    prompt = "Select LLM profile (current: " .. active_profile .. "):",
    format_item = function(item)
      local marker = (item == active_profile) and "* " or "  "
      return string.format("%s%s  [%s: %s]", marker, item, profiles[item].provider, profile_model(item))
    end,
  }, function(choice)
    if choice then
      apply_profile(choice)
    end
  end)
end, {
  nargs = "?",
  complete = function(arg_lead)
    local matches = {}
    for name in pairs(profiles) do
      if vim.startswith(name, arg_lead) then
        table.insert(matches, name)
      end
    end
    table.sort(matches)
    return matches
  end,
  desc = "Switch minuet-ai model profile",
})
