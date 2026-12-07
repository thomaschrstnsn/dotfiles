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

function M.checkout(arg, title)
	local function err(msg)
		vim.notify(msg, vim.log.levels.ERROR, { title = title })
	end
	local function info(msg)
		vim.notify(msg, vim.log.levels.INFO, { title = title })
	end

	local number, url_repo = M.parse_target(vim.trim(arg or ""))
	if not number then
		return err(string.format("Usage: :%s <number|github PR url>", title))
	end

	local repo, repo_err = M.run({ "gh", "repo", "view", "--json", "nameWithOwner", "--jq", ".nameWithOwner" })
	if not repo then
		return err("Could not determine current GitHub repo: " .. repo_err)
	end
	if url_repo and url_repo:lower() ~= repo:lower() then
		return err(string.format("PR is for %s, but current repo is %s", url_repo, repo))
	end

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

	return pr
end

return M
