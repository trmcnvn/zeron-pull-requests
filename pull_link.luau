local M = {}

function M.parse(url: string): any
	local repo, number, suffix = string.match(url, "^https://github%.com/([%w_.%-]+/[%w_.%-]+)/pull/(%d+)(.*)$")
	if not repo or string.find("/" .. repo .. "/", "/%.%.?/") then return nil end
	local n = tonumber(number)
	if not n or n < 1 or n > 2147483647 then return nil end
	if suffix ~= "" and not string.match(suffix, "^[/?#]") then return nil end
	local canonical = string.lower(repo)
	return { repo = canonical, number = n, url = `https://github.com/{canonical}/pull/{n}`, suffix = suffix }
end

function M.tab(ref, review)
	local target = if ref then ref.url .. ref.suffix else nil
	return {
		plugin = "pr-review", kind = "pr-review", icon = "pull-request",
		title = if ref then `{ref.repo} #{ref.number}` else "Pull Requests",
		data = { url = target, key = target or "inbox", review = review },
	}
end

return M
