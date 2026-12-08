-- PR reviews with zdiff.nvim (Zed-style multi-file diff) + remark.nvim (comments).
--
-- :ReviewPr <number|url>
--   1. checks the PR out with jj (see tc/jj_pr.lua)
--   2. opens :Zdiff against the PR base, <CR> jumps to the source line
--   3. comment with <leader>vc, then copy (<leader>vy) or create a pending
--      GitHub review and open it in the browser (<leader>vg)
--
-- remark's GitHub exporter finds the PR with `gh pr view`/`gh pr diff` for the
-- current git branch, which never works in a jj repo (detached HEAD). We pass
-- it the PR from :ReviewPr, or else a bookmark on @ or @-.

local jj_pr = require("tc.jj_pr")

local function err(msg)
	vim.notify(msg, vim.log.levels.ERROR, { title = "ReviewPr" })
end

-- base ref of the PR opened with :ReviewPr, nil before that
local function review_base()
	local pr = vim.g.review_pr
	return pr and (jj_pr.REMOTE .. "/" .. pr.base) or nil
end

local function zdiff_pr()
	local base = review_base()
	if not base then
		local default = vim.trim(vim.fn.system({ "git", "rev-parse", "--abbrev-ref", jj_pr.REMOTE .. "/HEAD" }))
		base = vim.v.shell_error == 0 and default or (jj_pr.REMOTE .. "/main")
	end
	vim.cmd("Zdiff " .. base)
end

local function review_pr(arg)
	local pr = jj_pr.checkout(arg, "ReviewPr")
	if not pr then
		return
	end
	vim.g.review_pr = { number = pr.number, base = pr.baseRefName, url = pr.url }
	zdiff_pr()
	jj_pr.splash_close()
end

local function pr_target()
	local pr = vim.g.review_pr
	if pr then
		return tostring(pr.number)
	end
	return jj_pr.wc_bookmark()
end

local function patch_github_exporter()
	local github = require("remark.exporters.github")
	local run = github.run
	github.run = function(cmd, stdin)
		if cmd[1] == "gh" and cmd[2] == "pr" and (cmd[3] == "view" or cmd[3] == "diff") then
			local target = pr_target()
			if target then
				cmd = vim.list_extend({ "gh", "pr", cmd[3], target }, cmd, 4)
			end
		end
		return run(cmd, stdin)
	end
end

-- zdiff has no API for its sessions, so this reaches into its internals
local function zdiff_session(buf)
	buf = buf or vim.api.nvim_get_current_buf()
	for _, session in pairs(require("zdiff")._sessions) do
		if session.buf == buf then
			return session
		end
	end
end

local function zdiff_err(msg)
	vim.notify("[zdiff] " .. msg, vim.log.levels.WARN)
end

--- comment on diff lines line1..line2 of a zdiff buffer. remark refuses diff
--- buffers, so this opens the source file and comments on the matching lines
--- there. A file header line comments on the whole file; deleted lines and
--- hunk headers are skipped since they have no line in the source.
local function zdiff_comment(line1, line2)
	local session = zdiff_session()
	if not session then
		return
	end
	local rendered = session.rendered
	local path, first, last, whole_file
	for line = line1, line2 do
		local source = rendered.sources[line]
		if source then
			if path and source.path ~= path then
				return zdiff_err("selection spans more than one file")
			end
			path = source.path
			if rendered.file_lines[line] then
				whole_file = true
			elseif not source.deleted and source.line then
				first = math.min(first or source.line, source.line)
				last = math.max(last or source.line, source.line)
			end
		end
	end
	if not path then
		return zdiff_err("no source line here")
	end
	if not whole_file and not first then
		return zdiff_err("only deleted lines selected, nothing to comment on in the source")
	end
	if whole_file and line1 == line2 then
		first = nil
	end

	session:remember_cursor()
	vim.cmd("normal! m'")
	vim.cmd("edit " .. vim.fn.fnameescape(session.model.root .. "/" .. path))
	if first then
		vim.api.nvim_win_set_cursor(0, { math.min(first, vim.api.nvim_buf_line_count(0)), 0 })
		vim.cmd(string.format("%d,%dRemarkComment", first, last))
	else
		vim.cmd("RemarkComment!")
	end
end

local function zdiff_comment_visual()
	local line1, line2 = vim.fn.line("v"), vim.fn.line(".")
	vim.cmd("normal! \27")
	zdiff_comment(math.min(line1, line2), math.max(line1, line2))
end

local function comment()
	if vim.bo.filetype == "zdiff" then
		local line = vim.api.nvim_win_get_cursor(0)[1]
		zdiff_comment(line, line)
	else
		vim.cmd("RemarkComment")
	end
end

--- ]z / [z: expand the next/previous file (collapsing all others) and scroll
--- its header line to the top of the window
local function zdiff_jump(dir)
	local session = zdiff_session()
	if not session then
		return
	end
	local files = session.model.files
	local cur = session.rendered.file_at_line[vim.api.nvim_win_get_cursor(0)[1]]
	local target
	if cur then
		target = cur + dir * vim.v.count1
	else -- on the title lines above the first file
		target = dir > 0 and vim.v.count1 or nil
	end
	if not target or target < 1 or target > #files then
		return
	end

	for index, file in ipairs(files) do
		if index ~= target then
			file.expanded = false
		end
	end
	if not files[target].expanded then
		local ok, toggle_err = require("zdiff.model").toggle_file(session.model, target, function(file)
			return require("zdiff.git").patch(session.model.root, session.model.target, file)
		end)
		if not ok then
			vim.notify("[zdiff] " .. (toggle_err or "could not load patch"), vim.log.levels.ERROR)
		end
	end
	session:render()

	for line, index in pairs(session.rendered.file_lines) do
		if index == target then
			vim.cmd("normal! m'")
			vim.api.nvim_win_set_cursor(0, { line, 0 })
			vim.cmd("normal! zt")
			return
		end
	end
end

--- " (7/15)" for file index, when the diff spans more than 10 files
local function file_progress(session, file_index)
	local total = #session.model.files
	if total > 10 then
		return string.format(" (%d/%d)", file_index, total)
	end
end

--- show file_progress at the end of every file header line, as virtual text
--- so the buffer text (which zdiff and zdiff_comment parse) stays untouched
local progress_ns = vim.api.nvim_create_namespace("tc.zdiff_progress")
local function patch_render()
	local Session = require("zdiff.session")
	local render = Session.render
	Session.render = function(self, ...)
		render(self, ...)
		vim.api.nvim_buf_clear_namespace(self.buf, progress_ns, 0, -1)
		for line, file_index in pairs(self.rendered.file_lines) do
			local progress = file_progress(self, file_index)
			if progress then
				vim.api.nvim_buf_set_extmark(self.buf, progress_ns, line - 1, #self.rendered.lines[line], {
					virt_text = { { progress, "Comment" } },
					virt_text_pos = "inline",
				})
			end
		end
	end
end

--- sticky file header: when the header line of the file at the top of a zdiff
--- window has scrolled off, show it in a float over the first line, styled
--- like treesitter-context (which can't attach itself: zdiff has no parser)
local sticky_ns = vim.api.nvim_create_namespace("tc.zdiff_sticky")
local sticky = {} -- win -> { win = float, buf = scratch }

local function sticky_close(win)
	local s = sticky[win]
	if s then
		pcall(vim.api.nvim_win_close, s.win, true)
		pcall(vim.api.nvim_buf_delete, s.buf, { force = true })
		sticky[win] = nil
	end
end

local function sticky_update(win)
	if not vim.api.nvim_win_is_valid(win) then
		return sticky_close(win)
	end
	local buf = vim.api.nvim_win_get_buf(win)
	local session = vim.bo[buf].filetype == "zdiff" and zdiff_session(buf)
	local rendered = session and session.rendered
	local top = vim.fn.line("w0", win)
	local file_index = rendered and rendered.file_at_line[top]
	local header
	if file_index then
		for line, index in pairs(rendered.file_lines) do
			if index == file_index then
				header = line
				break
			end
		end
	end
	if not header or header >= top then
		return sticky_close(win)
	end

	local s = sticky[win]
	if not s or not vim.api.nvim_win_is_valid(s.win) then
		sticky_close(win)
		s = { buf = vim.api.nvim_create_buf(false, true) }
		vim.bo[s.buf].bufhidden = "wipe"
		sticky[win] = s
	end
	local text = rendered.lines[header]
	local progress = file_progress(session, file_index)
	vim.api.nvim_buf_set_lines(s.buf, 0, -1, false, { text .. (progress or "") })
	vim.api.nvim_buf_clear_namespace(s.buf, sticky_ns, 0, -1)
	vim.api.nvim_buf_set_extmark(s.buf, sticky_ns, 0, 0, {
		end_row = 1,
		hl_group = "TreesitterContextBottom",
		hl_eol = true,
		priority = 1,
	})
	if progress then
		vim.api.nvim_buf_set_extmark(s.buf, sticky_ns, 0, #text, { end_col = #text + #progress, hl_group = "Comment", priority = 10 })
	end
	for _, hl in ipairs(rendered.highlights) do
		if hl.line == header then
			vim.api.nvim_buf_set_extmark(s.buf, sticky_ns, 0, hl.start_col, {
				end_col = hl.end_col >= 0 and hl.end_col or #text,
				hl_group = hl.group,
				priority = 10,
			})
		end
	end

	local textoff = vim.fn.getwininfo(win)[1].textoff
	local config = {
		relative = "win",
		win = win,
		row = 0,
		col = textoff,
		width = math.max(1, vim.api.nvim_win_get_width(win) - textoff),
		height = 1,
		focusable = false,
		style = "minimal",
		zindex = 20,
	}
	if s.win and vim.api.nvim_win_is_valid(s.win) then
		vim.api.nvim_win_set_config(s.win, config)
	else
		config.noautocmd = true
		s.win = vim.api.nvim_open_win(s.buf, false, config)
		vim.wo[s.win].winhighlight = "NormalFloat:TreesitterContext"
	end
end

local function sticky_setup()
	local group = vim.api.nvim_create_augroup("tc.zdiff_sticky", { clear = true })
	vim.api.nvim_create_autocmd({ "WinScrolled", "WinResized", "CursorMoved", "TextChanged", "BufWinEnter" }, {
		group = group,
		callback = function()
			-- every window showing a zdiff buffer, plus ones that just stopped
			local wins = {}
			for win in pairs(sticky) do
				wins[win] = true
			end
			for _, win in ipairs(vim.api.nvim_list_wins()) do
				if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "zdiff" then
					wins[win] = true
				end
			end
			for win in pairs(wins) do
				sticky_update(win)
			end
		end,
	})
	vim.api.nvim_create_autocmd("WinClosed", {
		group = group,
		callback = function(ev)
			sticky_close(tonumber(ev.match))
		end,
	})
end

return {
	{
		"martindur/zdiff.nvim",
		cmd = "Zdiff",
		config = patch_render,
		init = function()
			sticky_setup()
			vim.api.nvim_create_autocmd("FileType", {
				pattern = "zdiff",
				callback = function(ev)
					local function map(lhs, rhs, desc)
						vim.keymap.set("n", lhs, rhs, { buffer = ev.buf, desc = desc })
					end
					map("<CR>", "<cmd>ZdiffOpen<cr>", "Open source line")
					map("<Tab>", "<cmd>ZdiffToggle<cr>", "Toggle file")
					map("R", "<cmd>ZdiffRefresh<cr>", "Refresh diff")
					map("q", "<cmd>bdelete<cr>", "Close diff")
					map("c", comment, "Comment line")
					vim.keymap.set("x", "c", zdiff_comment_visual, { buffer = ev.buf, desc = "Comment selection" })
					vim.keymap.set("x", "<leader>vc", zdiff_comment_visual, { buffer = ev.buf, desc = "Comment selection" })
					for _, lhs in ipairs({ "]z", "]]" }) do
						map(lhs, function()
							zdiff_jump(1)
						end, "Next file (expanded)")
					end
					for _, lhs in ipairs({ "[z", "[[" }) do
						map(lhs, function()
							zdiff_jump(-1)
						end, "Prev file (expanded)")
					end
				end,
			})
		end,
		keys = {
			{ "<leader>vd", zdiff_pr, desc = "Diff vs PR base (zdiff)" },
			{ "<leader>vD", "<cmd>Zdiff<cr>", desc = "Diff uncommitted (zdiff)" },
		},
	},
	{
		"smnatale/remark.nvim",
		cmd = { "RemarkStart", "RemarkComment", "RemarkComments", "RemarkDone", "RemarkView", "RemarkExport" },
		opts = {
			virtual_text = true,
			github = {
				mode = "run", -- create the pending review directly
				open = true, -- then open the PR's files tab in the browser
			},
		},
		config = function(_, opts)
			require("remark").setup(opts)
			patch_github_exporter()
		end,
		init = function()
			vim.api.nvim_create_user_command("ReviewPr", function(cmd)
				review_pr(cmd.args)
			end, { nargs = 1, desc = "Check out PR with jj and open it in zdiff" })
		end,
		keys = {
			{ "<leader>v", "", desc = "+review" },
			{ "<leader>vc", comment, desc = "Comment line" },
			{ "<leader>vc", ":RemarkComment<cr>", mode = "x", silent = true, desc = "Comment selection" },
			{ "<leader>vf", "<cmd>RemarkComment!<cr>", desc = "Comment file" },
			{ "<leader>ve", "<cmd>RemarkEdit<cr>", desc = "Edit comment" },
			{ "<leader>vx", "<cmd>RemarkDelete<cr>", desc = "Delete comment" },
			{ "<leader>vl", "<cmd>RemarkComments<cr>", desc = "List comments" },
			{ "<leader>vv", "<cmd>RemarkView<cr>", desc = "View review" },
			{ "<leader>vq", "<cmd>RemarkExport quickfix<cr>", desc = "Comments to quickfix" },
			{ "<leader>vy", "<cmd>RemarkDone<cr>", desc = "Copy review to clipboard" },
			{ "<leader>vg", "<cmd>RemarkExport github<cr>", desc = "Pending review on GitHub + open" },
			{ "<leader>vX", "<cmd>RemarkClear<cr>", desc = "Clear review" },
			{
				"<leader>gR",
				function()
					vim.ui.input({ prompt = "PR number or URL: " }, function(input)
						if input and input ~= "" then
							vim.cmd("ReviewPr " .. input)
						end
					end)
				end,
				desc = "Review PR (zdiff + remark + jj)",
			},
		},
	},
}
