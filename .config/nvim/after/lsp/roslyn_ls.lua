-- Roslyn LSP override for C# / .NET (nvim-lspconfig server: 'roslyn_ls')
-- Placed in after/lsp/ so it loads AFTER nvim-lspconfig/lsp/roslyn_ls.lua
-- (otherwise nvim-lspconfig's defaults overwrite root_dir, cmd, and settings).
-- Inherits handlers, commands (including completionComplexEdit), and on_attach
-- (refresh_diagnostics) from nvim-lspconfig, plus global cmp_nvim_lsp
-- capabilities from vim.lsp.config("*", ...) in myinit.lua.

local scaffolding = {}

local function resolve_roslyn_bin()
  local candidates = {
    "Microsoft.CodeAnalysis.LanguageServer",
    "roslyn-language-server",
    vim.fn.expand("~/.dotnet/tools/roslyn-language-server"),
  }
  for _, bin in ipairs(candidates) do
    if vim.fn.executable(bin) == 1 then
      return bin
    end
  end
  return vim.fn.expand("~/.dotnet/tools/roslyn-language-server")
end

local function is_decompiled(bufname)
  local _, endpos = bufname:find("[/\\]MetadataAsSource[/\\]")
  if endpos == nil then
    return false
  end
  return vim.fn.finddir(bufname:sub(1, endpos), vim.uv.os_tmpdir()) ~= ""
end

local function is_safe_scaffold_dir(dir)
  if not dir or dir == "" or vim.fn.isdirectory(dir) ~= 1 then
    return false
  end
  local norm = vim.fs.normalize(dir)
  local home = vim.env.HOME and vim.fs.normalize(vim.env.HOME) or nil
  local tmp = vim.uv.os_tmpdir() and vim.fs.normalize(vim.uv.os_tmpdir()) or nil
  if norm == "/" or norm == home or norm == tmp then
    return false
  end
  return true
end

-- Shallow check (root + immediate children) so we don't stall on huge repos
-- and don't scaffold at a monorepo root that already has sibling .csproj/.sln files.
local function has_dotnet_project(dir, depth)
  if depth < 0 or vim.fn.isdirectory(dir) ~= 1 then
    return false
  end
  for name, kind in vim.fs.dir(dir) do
    if kind == "file" and (name:match("%.sln[x]?$") or name:match("%.csproj$")) then
      return true
    elseif
      kind == "directory"
      and depth > 0
      and name ~= ".git"
      and name ~= "bin"
      and name ~= "obj"
      and name ~= "node_modules"
    then
      if has_dotnet_project(vim.fs.joinpath(dir, name), depth - 1) then
        return true
      end
    end
  end
  return false
end

local function read_file_bytes(path)
  local fd = vim.uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local stat = vim.uv.fs_fstat(fd)
  local data = stat and vim.uv.fs_read(fd, stat.size, 0) or nil
  vim.uv.fs_close(fd)
  return data
end

local function write_file_bytes(path, data)
  local fd = vim.uv.fs_open(path, "w", 438)
  if not fd then
    return false
  end
  vim.uv.fs_write(fd, data, 0)
  vim.uv.fs_close(fd)
  return true
end

local function scaffold_dotnet_console(dir, bufnr, on_dir)
  if scaffolding[dir] then
    table.insert(scaffolding[dir], { bufnr = bufnr, on_dir = on_dir })
    return
  end

  local program_cs = vim.fs.joinpath(dir, "Program.cs")
  local existing_program = read_file_bytes(program_cs)

  scaffolding[dir] = { { bufnr = bufnr, on_dir = on_dir } }
  vim.notify("Initializing dotnet console project in " .. dir .. "...", vim.log.levels.INFO, { title = "roslyn_ls" })

  -- Only pass --force when Program.cs already exists (and restore its contents after)
  -- so we never clobber existing user code.
  local cmd = { "dotnet", "new", "console" }
  if existing_program ~= nil then
    table.insert(cmd, "--force")
  end

  vim.system(
    cmd,
    { cwd = dir, text = true },
    vim.schedule_wrap(function(res)
      local waiters = scaffolding[dir] or {}
      scaffolding[dir] = nil

      if existing_program ~= nil then
        write_file_bytes(program_cs, existing_program)
      end

      if res.code ~= 0 then
        local err = vim.trim((res.stderr and res.stderr ~= "" and res.stderr) or (res.stdout or ""))
        vim.notify(
          "Auto-init `dotnet new console` failed in " .. dir .. (err ~= "" and (": " .. err) or ""),
          vim.log.levels.WARN,
          { title = "roslyn_ls" }
        )
        return
      end

      vim.notify("Initialized dotnet console project in " .. dir, vim.log.levels.INFO, { title = "roslyn_ls" })

      local norm_program = vim.fs.normalize(program_cs)
      for _, waiter in ipairs(waiters) do
        if vim.api.nvim_buf_is_valid(waiter.bufnr) then
          -- If the user opened a brand-new empty Program.cs, load the generated template
          if existing_program == nil then
            local bname = vim.fs.normalize(vim.api.nvim_buf_get_name(waiter.bufnr))
            if bname == norm_program and not vim.bo[waiter.bufnr].modified then
              local lines = vim.api.nvim_buf_get_lines(waiter.bufnr, 0, -1, false)
              if #lines == 1 and lines[1] == "" then
                vim.api.nvim_buf_call(waiter.bufnr, function()
                  vim.cmd("silent! edit")
                end)
              end
            end
          end
          waiter.on_dir(dir)
        end
      end
    end)
  )
end

---@type vim.lsp.Config
return {
  cmd = {
    resolve_roslyn_bin(),
    "--stdio",
    "--autoLoadProjects",
  },

  filetypes = { "cs" },

  root_dir = function(bufnr, on_dir)
    local bufname = vim.api.nvim_buf_get_name(bufnr)
    if bufname == "" or vim.bo[bufnr].buftype ~= "" then
      return
    end

    -- Preserve decompiled metadata navigation (e.g. `gd` into .NET BCL types)
    if is_decompiled(bufname) then
      local prev_buf = vim.fn.bufnr("#")
      local client = vim.lsp.get_clients({
        name = "roslyn_ls",
        bufnr = prev_buf ~= -1 and prev_buf or nil,
      })[1]
      if client then
        on_dir(client.config.root_dir)
      end
      return
    end

    -- 1. Prefer an existing solution (.sln/.slnx) root over a nested .csproj
    local root = vim.fs.root(bufnr, function(fname)
      return fname:match("%.sln[x]?$") ~= nil
    end)

    if not root then
      root = vim.fs.root(bufnr, function(fname)
        return fname:match("%.csproj$") ~= nil
      end)
    end

    if root then
      on_dir(root)
      return
    end

    -- 2. No project initialized yet: scaffold a dotnet console project once
    if vim.fn.executable("dotnet") ~= 1 then
      return
    end

    local file_dir = vim.fs.dirname(bufname)
    local git_root = vim.fs.root(bufnr, ".git")
    local target_dir = file_dir
    if git_root and not has_dotnet_project(git_root, 1) then
      target_dir = git_root
    end

    if not is_safe_scaffold_dir(target_dir) then
      return
    end

    scaffold_dotnet_console(target_dir, bufnr, on_dir)
  end,

  -- Deep-merged with vim.lsp.config("*", ...) (cmp_nvim_lsp) and nvim-lspconfig
  -- (diagnostic.dynamicRegistration = true). Enables Roslyn LSP snippets via nvim-cmp + LuaSnip.
  capabilities = {
    textDocument = {
      completion = {
        completionItem = {
          snippetSupport = true,
        },
      },
    },
  },

  settings = {
    ["csharp|completion"] = {
      dotnet_show_name_completion_suggestions = true,
      dotnet_show_completion_items_from_unimported_namespaces = true,
      dotnet_provide_regex_completions = true,
    },
    ["csharp|inlay_hints"] = {
      csharp_enable_inlay_hints_for_implicit_object_creation = true,
      csharp_enable_inlay_hints_for_implicit_variable_types = true,
      csharp_enable_inlay_hints_for_lambda_parameter_types = true,
      csharp_enable_inlay_hints_for_types = true,
      dotnet_enable_inlay_hints_for_indexer_parameters = true,
      dotnet_enable_inlay_hints_for_literal_parameters = true,
      dotnet_enable_inlay_hints_for_object_creation_parameters = true,
      dotnet_enable_inlay_hints_for_other_parameters = true,
      dotnet_enable_inlay_hints_for_parameters = true,
      dotnet_suppress_inlay_hints_for_parameters_that_differ_only_by_suffix = true,
      dotnet_suppress_inlay_hints_for_parameters_that_match_argument_name = true,
      dotnet_suppress_inlay_hints_for_parameters_that_match_method_intent = true,
    },
    ["csharp|background_analysis"] = {
      dotnet_analyzer_diagnostics_scope = "fullSolution",
      dotnet_compiler_diagnostics_scope = "fullSolution",
    },
    ["csharp|code_lens"] = {
      dotnet_enable_references_code_lens = true,
      dotnet_enable_tests_code_lens = true,
    },
    ["csharp|symbol_search"] = {
      dotnet_search_reference_assemblies = true,
    },
    ["csharp|formatting"] = {
      dotnet_organize_imports_on_format = true,
    },
  },
}
