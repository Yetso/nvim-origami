-- Since nvim 0.13, `foldexpr` can be a Lua function, which is called much faster than `v:lua`
local functionFoldexpr = vim.fn.has("nvim-0.13") == 1

---Sets the fold options in every window showing the buffer, except in diff mode (see #30).
---The autocmds can fire for a buffer that is not in the current window, e.g. `LspAttach` after
---the user switched windows, so the current window must not be used.
---@param bufnr number
---@param foldmethod string
---@param foldexpr string|function
---@return boolean set whether a window showed the buffer
local function setFoldOptions(bufnr, foldmethod, foldexpr)
	local set = false
	for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
		if not vim.wo[win].diff then
			vim.wo[win][0].foldmethod = foldmethod
			vim.wo[win][0].foldexpr = foldexpr
			set = true
		end
	end
	return set
end

---@param bufnr? number defaults to 0 for the current buffer
---@param clientId? number|nil nil for any
local function checkForLsp(bufnr, clientId)
	if not bufnr or bufnr == 0 then bufnr = vim.api.nvim_get_current_buf() end

	local foldingClients =
		vim.lsp.get_clients { bufnr = bufnr, id = clientId, method = "textDocument/foldingRange" }
	if #foldingClients == 0 then return end
	local foldexpr = functionFoldexpr and vim.lsp.foldexpr or "v:lua.vim.lsp.foldexpr()"
	if setFoldOptions(bufnr, "expr", foldexpr) then vim.b[bufnr].origami_folding_provider = "lsp" end
end

---@param bufnr? number defaults to 0 for the current buffer
---@param filetype? string
local function checkForTreesitterWithFallback(bufnr, filetype)
	if not bufnr or bufnr == 0 then bufnr = vim.api.nvim_get_current_buf() end
	-- always prioritize LSP over treesitter parser for folding
	if vim.b[bufnr].origami_folding_provider == "lsp" then return end

	local ok, parser = pcall(vim.treesitter.get_parser, bufnr)
	local lang = ok and parser and parser:lang()
	local folds = lang and vim.treesitter.query.get(lang, "folds")

	if folds then
		local foldexpr = functionFoldexpr and vim.treesitter.foldexpr
			or "v:lua.vim.treesitter.foldexpr()"
		if setFoldOptions(bufnr, "expr", foldexpr) then
			vim.b[bufnr].origami_folding_provider = "treesitter"
		end
	else
		local fallback =
			require("origami.config").config.useLspFoldsWithTreesitterFallback.foldmethodIfNeitherIsAvailable
		if type(fallback) == "function" then fallback = fallback(bufnr) end
		if setFoldOptions(bufnr, fallback, "") then vim.b[bufnr].origami_folding_provider = fallback end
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

-- initialize on the existing buffer in case of lazy-loading
local listedBufs = vim.fn.getbufinfo { buflisted = 1 }
for _, buf in ipairs(listedBufs) do
	checkForLsp(buf.bufnr)
	checkForTreesitterWithFallback(buf.bufnr)
end
