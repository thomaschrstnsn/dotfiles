-- octo.nvim with a jj-aware PR review flow.
--
-- :OctoReviewPr <number|url>
--   1. checks the PR out with jj (see tc/jj_pr.lua)
--   2. opens the PR in octo and starts/resumes a review
--
-- Octo detects "am I on the PR branch" via `git rev-parse @{u}`, which never
-- works in a jj repo (detached HEAD). We patch that check so `use_local_fs`
-- puts real files (with LSP) on the right side of the review diff.

local jj_pr = require("tc.jj_pr")

local function err(msg)
	vim.notify(msg, vim.log.levels.ERROR, { title = "OctoReviewPr" })
end

local function wait_for_octo_pr_buffer(bufnr, cb, timeout_ms)
	local deadline = vim.uv.now() + (timeout_ms or 20000)
	local function poll()
		local ok, buffer = pcall(function()
			return octo_buffers[bufnr]
		end)
		if ok and buffer and buffer.node then
			return cb()
		end
		if vim.uv.now() > deadline then
			return err("Timed out waiting for octo to load the PR")
		end
		vim.defer_fn(poll, 100)
	end
	poll()
end

local function review_pr(arg)
	local pr = jj_pr.checkout(arg, "OctoReviewPr")
	if not pr then
		return
	end
	local number, repo = pr.number, pr.repo

	vim.cmd("edit " .. require("octo.utils").get_pull_request_uri(number, repo))
	local bufnr = vim.api.nvim_get_current_buf()
	wait_for_octo_pr_buffer(bufnr, function()
		if vim.api.nvim_get_current_buf() ~= bufnr then
			vim.api.nvim_set_current_buf(bufnr)
		end
		require("octo.reviews").start_or_resume_review()
		jj_pr.splash_close()
	end)
end

return {
	{
		"pwntester/octo.nvim",
		opts = {
			use_local_fs = true,
		},
		config = function(_, opts)
			require("octo").setup(opts)

			local utils = require("octo.utils")
			local git_in_pr_branch = utils.in_pr_branch
			utils.in_pr_branch = function(pr)
				local head = pr and pr.right and pr.right.commit
				return jj_pr.wc_at_commit(head) or git_in_pr_branch(pr)
			end

			vim.api.nvim_create_user_command("OctoReviewPr", function(cmd)
				review_pr(cmd.args)
			end, { nargs = 1, desc = "Check out PR with jj and start an octo review" })
		end,
		cmd = { "Octo", "OctoReviewPr" },
		keys = {
			-- keep the snacks gh pickers (plugins/gh.lua) on these
			{ "<leader>gi", false },
			{ "<leader>gI", false },
			{ "<leader>gp", false },
			{ "<leader>gP", false },
			{
				"<leader>gR",
				function()
					vim.ui.input({ prompt = "PR number or URL: " }, function(input)
						if input and input ~= "" then
							vim.cmd("OctoReviewPr " .. input)
						end
					end)
				end,
				desc = "Review PR (Octo + jj)",
			},
		},
	},
}
