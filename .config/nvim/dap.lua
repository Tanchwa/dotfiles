local dap = require('dap')

-- 1. Define the adapter
dap.adapters.python = {
  type = 'executable',
  command = 'python3', -- or path/to/venv/bin/python
  args = { '-m', 'debugpy.adapter' },
}

-- 2. Define configurations
dap.configurations.python = {
  {
    type = 'python',
    request = 'launch',
    name = "Launch file",
    program = "${file}",
    pythonPath = function()
      -- Automatically find venv/python
      local cwd = vim.fn.getcwd()
      if vim.fn.executable(cwd .. '/venv/bin/python') == 1 then
        return cwd .. '/venv/bin/python'
      elseif vim.fn.executable(cwd .. '/.venv/bin/python') == 1 then
        return cwd .. '/.venv/bin/python'
      else
        return '/usr/bin/python'
      end
    end,
  },
}

-- 3. Breakpoint / stopped signs (defaults: B, C, L, ->), styled to match gruvbox
vim.fn.sign_define('DapBreakpoint', { text = 'B', texthl = 'GruvboxRedSign', linehl = '', numhl = '' })
vim.fn.sign_define('DapBreakpointCondition', { text = 'C', texthl = 'GruvboxOrangeSign', linehl = '', numhl = '' })
vim.fn.sign_define('DapLogPoint', { text = 'L', texthl = 'GruvboxBlueSign', linehl = '', numhl = '' })
vim.fn.sign_define('DapStopped', { text = '->', texthl = 'GruvboxYellowSign', linehl = 'DapStoppedLine', numhl = '' })
vim.fn.sign_define('DapBreakpointRejected', { text = 'B', texthl = 'Comment', linehl = '', numhl = '' })

vim.api.nvim_set_hl(0, 'DapStoppedLine', { link = 'CursorLine' })

-- 4. Mappings for the typical debug flow (toggle breakpoint -> continue -> step -> inspect),
-- following the examples in :help dap-mappings
vim.keymap.set('n', '<F5>', function() dap.continue() end, { desc = 'Dap: Continue' })
vim.keymap.set('n', '<F10>', function() dap.step_over() end, { desc = 'Dap: Step over' })
vim.keymap.set('n', '<F11>', function() dap.step_into() end, { desc = 'Dap: Step into' })
vim.keymap.set('n', '<F12>', function() dap.step_out() end, { desc = 'Dap: Step out' })
vim.keymap.set('n', '<leader>b', function() dap.toggle_breakpoint() end, { desc = 'Dap: Toggle breakpoint' })
vim.keymap.set('n', '<leader>B', function() dap.set_breakpoint() end, { desc = 'Dap: Conditional breakpoint' })
vim.keymap.set('n', '<leader>lp', function()
  dap.set_breakpoint(nil, nil, vim.fn.input('Log point message: '))
end, { desc = 'Dap: Log point' })
vim.keymap.set('n', '<leader>dr', function() dap.repl.open() end, { desc = 'Dap: Open REPL' })
vim.keymap.set('n', '<leader>dl', function() dap.run_last() end, { desc = 'Dap: Run last' })
vim.keymap.set('n', '<leader>dt', function() dap.terminate() end, { desc = 'Dap: Terminate' })
vim.keymap.set('n', '<leader>du', function() require('dap').up() end, { desc = 'DAP Stack Up' })
vim.keymap.set('n', '<leader>dd', function() require('dap').down() end, { desc = 'DAP Stack Down' })

-- 5. Widgets for ad-hoc inspection (:help dap-widgets) - this is the floating hover/scopes
-- popup shown in the nvim-dap repo's demo
vim.keymap.set({ 'n', 'v' }, '<leader>dh', function()
  require('dap.ui.widgets').hover()
end, { desc = 'Dap: Hover widget' })
vim.keymap.set({ 'n', 'v' }, '<leader>dp', function()
  require('dap.ui.widgets').preview()
end, { desc = 'Dap: Preview widget' })
vim.keymap.set('n', '<leader>df', function()
  local widgets = require('dap.ui.widgets')
  widgets.centered_float(widgets.frames)
end, { desc = 'Dap: Frames widget' })
vim.keymap.set('n', '<leader>ds', function()
  local widgets = require('dap.ui.widgets')
  widgets.centered_float(widgets.scopes)
end, { desc = 'Dap: Scopes widget' })
