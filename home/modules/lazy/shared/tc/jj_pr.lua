-- Check out a GitHub PR with jj, shared by the octo and remark review flows.
--
-- require("tc.jj_pr").checkout(arg, title)
--   1. verifies the PR belongs to the current repo (errors otherwise)
--   2. if the working copy is not already on the PR head commit:
--      fetches the head and base bookmarks, tracks the head bookmark and
--      `jj new`s on top of it
--   returns the PR ({ number, repo, url, headRefName, headRefOid, baseRefName })
--   or nil after notifying the error

local M = {}

M.REMOTE = "origin"

function M.run(cmd)
	local res = vim.system(cmd, { text = true }):wait()
	local out = vim.trim(res.stdout or "")
	if res.code ~= 0 then
		return nil, vim.trim(res.stderr or "") ~= "" and vim.trim(res.stderr) or out
	end
	return out
end

--- true when @ or @- is exactly the given commit
function M.wc_at_commit(commit_id)
	if not commit_id or commit_id == "" then
		return false
	end
	local out = M.run({
		"jj",
		"log",
		"--ignore-working-copy",
		"--no-graph",
		"-r",
		string.format("(@ | @-) & commit_id(%s)", commit_id),
		"-T",
		"commit_id",
	})
	return out ~= nil and out ~= ""
end

--- name of a local bookmark on @ or @-, nil when there is none
function M.wc_bookmark()
	local out = M.run({
		"jj",
		"log",
		"--ignore-working-copy",
		"--no-graph",
		"-r",
		"latest((@ | @-) & bookmarks())",
		"-T",
		'local_bookmarks.map(|b| b.name()).join("\\n")',
	})
	if not out or out == "" then
		return nil
	end
	return vim.split(out, "\n", { plain = true })[1]
end

--- parse "123", "#123" or "https://github.com/owner/repo/pull/123[/...]"
function M.parse_target(arg)
	local num = arg:match("^#?(%d+)$")
	if num then
		return tonumber(num), nil
	end
	local repo, n = arg:match("github%.com/([^/]+/[^/]+)/pull/(%d+)")
	if repo then
		return tonumber(n), repo
	end
	return nil, nil
end

-- Startup splash for the `review` script: names buffer 1 so the snacks
-- dashboard skips it, and shows the checkout's progress until the review opens.
local splash_ns = vim.api.nvim_create_namespace("tc.jj_pr.splash")
local splash_buf

local function splash_valid()
	return splash_buf and vim.api.nvim_buf_is_valid(splash_buf)
end

--- append a line to the splash (no-op without one) and redraw before blocking
function M.splash_status(msg, hl)
	if not splash_valid() then
		return
	end
	vim.bo[splash_buf].modifiable = true
	local row = vim.api.nvim_buf_line_count(splash_buf)
	vim.api.nvim_buf_set_lines(splash_buf, row, row, false, { "  " .. msg })
	vim.api.nvim_buf_set_extmark(splash_buf, splash_ns, row, 0, { end_col = #msg + 2, hl_group = hl or "Comment" })
	vim.bo[splash_buf].modifiable = false
	vim.cmd("redraw")
end

--- turn the current (startup) buffer into the splash for reviewing `arg`
function M.splash(arg)
	splash_buf = vim.api.nvim_get_current_buf()
	vim.api.nvim_buf_set_name(splash_buf, "review://" .. arg)
	-- vim.wo[0][0] is :setlocal, so the review buffer gets the usual window options
	local bo, wo = vim.bo[splash_buf], vim.wo[0][0]
	bo.buftype, bo.bufhidden, bo.swapfile = "nofile", "wipe", false
	wo.number, wo.relativenumber, wo.cursorline, wo.signcolumn = false, false, false, "no"
	local title = "  Reviewing PR " .. arg
	vim.api.nvim_buf_set_lines(splash_buf, 0, -1, false, { "", title, "" })
	vim.api.nvim_buf_set_extmark(splash_buf, splash_ns, 1, 0, { end_col = #title, hl_group = "Title" })
	bo.modifiable = false
	M.splash_status("Starting Neovim …")
end

--- wipe the splash once the review has replaced it in the window
function M.splash_close()
	if splash_valid() and vim.fn.bufwinid(splash_buf) == -1 then
		vim.api.nvim_buf_delete(splash_buf, { force = true })
	end
	splash_buf = nil
end

function M.checkout(arg, title)
	local function err(msg)
		M.splash_status("✗ " .. msg, "DiagnosticError")
		vim.notify(msg, vim.log.levels.ERROR, { title = title })
	end
	local function info(msg)
		M.splash_status("• " .. msg)
		vim.notify(msg, vim.log.levels.INFO, { title = title })
	end
	local function step(msg)
		M.splash_status("• " .. msg)
	end

	local number, url_repo = M.parse_target(vim.trim(arg or ""))
	if not number then
		return err(string.format("Usage: :%s <number|github PR url>", title))
	end

	step("Looking up the GitHub repository …")
	local repo, repo_err = M.run({ "gh", "repo", "view", "--json", "nameWithOwner", "--jq", ".nameWithOwner" })
	if not repo then
		return err("Could not determine current GitHub repo: " .. repo_err)
	end
	if url_repo and url_repo:lower() ~= repo:lower() then
		return err(string.format("PR is for %s, but current repo is %s", url_repo, repo))
	end

	step(string.format("Fetching PR #%d from %s …", number, repo))
	local json, pr_err = M.run({
		"gh",
		"pr",
		"view",
		tostring(number),
		"--repo",
		repo,
		"--json",
		"number,url,headRefName,headRefOid,baseRefName,isCrossRepository",
	})
	if not json then
		return err(string.format("Could not fetch PR #%d: %s", number, pr_err))
	end
	local pr = vim.json.decode(json)
	pr.repo = repo

	if not M.wc_at_commit(pr.headRefOid) then
		if pr.isCrossRepository then
			return err("PRs from forks are not supported (head branch is not on " .. M.REMOTE .. ")")
		end
		local head = pr.headRefName
		info(string.format("Fetching %s@%s ...", head, M.REMOTE))
		local _, fetch_err = M.run({
			"jj",
			"git",
			"fetch",
			"--remote",
			M.REMOTE,
			"--branch",
			"exact:" .. head,
			"--branch",
			"exact:" .. pr.baseRefName,
		})
		if fetch_err then
			return err("jj git fetch failed: " .. fetch_err)
		end
		-- creates the local bookmark; harmless if already tracked
		M.run({ "jj", "bookmark", "track", head .. "@" .. M.REMOTE })
		step(string.format("Checking out %s with jj new …", head))
		local _, new_err = M.run({ "jj", "new", head .. "@" .. M.REMOTE })
		if new_err then
			return err("jj new failed: " .. new_err)
		end
		if not M.wc_at_commit(pr.headRefOid) then
			return err(string.format("Working copy is not on PR head %s after checkout", pr.headRefOid:sub(1, 12)))
		end
		vim.cmd("checktime")
		info(string.format("Working copy is now on top of %s", head))
	end

	step(string.format("#%d: %s → %s, opening review …", pr.number, pr.headRefName, pr.baseRefName))
	return pr
end

return M
