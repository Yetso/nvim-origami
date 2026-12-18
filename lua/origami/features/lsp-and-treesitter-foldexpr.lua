-- Since nvim 0.13, `foldexpr` can be a Lua function, which is called much faster than `v:lua`
local functionFoldexpr = vim.fn.has("nvim-0.13") == 1

---Sets the fold options in every window showing the buffer, except in diff mode (see #30).
---The autocmds can fire for a buffer that is not in the current window, e.g. `LspAttach` after
---the user switched windows, so the current window must not be used.
---@param bufnr number
---@param foldmethod string
---@param foldexpr string|function
---@param wins? number[] windows to set the options in, defaults to all windows showing the buffer
---@return boolean set whether a window showed the buffer
local function setFoldOptions(bufnr, foldmethod, foldexpr, wins)
	local set = false
	for _, win in ipairs(wins or vim.fn.win_findbuf(bufnr)) do
		-- the autocmd window only shows the buffer while e.g. `bufload()` runs its autocmds
		if not vim.wo[win].diff and vim.fn.win_gettype(win) ~= "autocmd" then
			vim.wo[win][0].foldmethod = foldmethod
			vim.wo[win][0].foldexpr = foldexpr
			-- remember the window is set up for the buffer, see the `BufWinEnter` autocmd
			vim.w[win].origami_folds_buf = bufnr
			set = true
		end
	end
	return set
end

---@param bufnr? number defaults to 0 for the current buffer
---@param clientId? number|nil nil for any
---@param wins? number[] defaults to all windows showing the buffer
local function checkForLsp(bufnr, clientId, wins)
	if not bufnr or bufnr == 0 then bufnr = vim.api.nvim_get_current_buf() end

	local foldingClients =
		vim.lsp.get_clients { bufnr = bufnr, id = clientId, method = "textDocument/foldingRange" }
	if #foldingClients == 0 then return end
	local foldexpr = functionFoldexpr and vim.lsp.foldexpr or "v:lua.vim.lsp.foldexpr()"
	if setFoldOptions(bufnr, "expr", foldexpr, wins) then
		vim.b[bufnr].origami_folding_provider = "lsp"
	end
end

---@param bufnr? number defaults to 0 for the current buffer
---@param filetype? string
---@param wins? number[] defaults to all windows showing the buffer
local function checkForTreesitterWithFallback(bufnr, filetype, wins)
	if not bufnr or bufnr == 0 then bufnr = vim.api.nvim_get_current_buf() end
	-- always prioritize LSP over treesitter parser for folding
	if vim.b[bufnr].origami_folding_provider == "lsp" then return end

	local ok, parser = pcall(vim.treesitter.get_parser, bufnr)
	local lang = ok and parser and parser:lang()
	local folds = lang and vim.treesitter.query.get(lang, "folds")

	if folds then
		local foldexpr = functionFoldexpr and vim.treesitter.foldexpr
			or "v:lua.vim.treesitter.foldexpr()"
		if setFoldOptions(bufnr, "expr", foldexpr, wins) then
			vim.b[bufnr].origami_folding_provider = "treesitter"
		end
	else
		local fallback =
			require("origami.config").config.useLspFoldsWithTreesitterFallback.foldmethodIfNeitherIsAvailable
		if type(fallback) == "function" then fallback = fallback(bufnr) end
		if setFoldOptions(bufnr, fallback, "", wins) then
			vim.b[bufnr].origami_folding_provider = fallback
		end
	end
end

--------------------------------------------------------------------------------

local group = vim.api.nvim_create_augroup("origami.foldexpr", { clear = true })

vim.api.nvim_create_autocmd("LspAttach", {
	desc = "Origami: Use LSP as folding provider if client supports it",
	group = group,
	callback = function(ctx) checkForLsp(ctx.buf, ctx.data.client_id) end,
})

vim.api.nvim_create_autocmd("FileType", {
	desc = "Origami: Use Treesitter as folding provider if there is a parser for it",
	group = group,
	callback = function(ctx) checkForTreesitterWithFallback(ctx.buf, ctx.match) end,
})

-- `FileType` and `LspAttach` can fire while the buffer is not shown in any window (e.g. a buffer
-- loaded in the background by an LSP rename), so set the options when the buffer gets shown.
vim.api.nvim_create_autocmd("BufWinEnter", {
	desc = "Origami: Set folding provider in windows not set up for the buffer yet",
	group = group,
	callback = function(ctx)
		local win = vim.api.nvim_get_current_win()
		if vim.api.nvim_win_get_buf(win) ~= ctx.buf or vim.w[win].origami_folds_buf == ctx.buf then
			return
		end
		checkForLsp(ctx.buf, nil, { win })
		checkForTreesitterWithFallback(ctx.buf, nil, { win })
	end,
})

-- initialize on the existing buffer in case of lazy-loading
local listedBufs = vim.fn.getbufinfo { buflisted = 1 }
for _, buf in ipairs(listedBufs) do
	checkForLsp(buf.bufnr)
	checkForTreesitterWithFallback(buf.bufnr)
end
