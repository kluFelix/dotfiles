-- dadbod results as Markdown.
--
-- vim-dadbod hands the MySQL/MariaDB client's stdout straight to the result
-- buffer, and with -t the client draws a +---+ grid of its own. The wrapper in
-- autoload/db/adapter/mdbatch.vim drops that flag, so results arrive as the
-- tab-separated rows the client uses for all non-interactive output; the hook
-- at the bottom turns those rows into a Markdown table and aligns them with
-- the formatter from mdformat.lua.
--
-- `:edit` in a result buffer reloads the raw client output from disk. dadbod-ui's
-- result-buffer helpers that read the +---+ grid (folding, `vic` yank cell,
-- `<C-]>` foreign key jump, `yh` yank header) do not work here. To get the grid
-- back, remove the wrapper or the two adapter assignments below.

local md = require("mdformat")

local M = {}

-- Schemes served by the mdbatch wrapper, i.e. the ones whose results are
-- tab-separated. Everything else keeps vim-dadbod's own output untouched.
M.schemes = { mysql = true, mariadb = true }

if #vim.api.nvim_get_runtime_file("autoload/db/adapter/mdbatch.vim", false) > 0 then
    vim.g.db_adapter_mysql = vim.g.db_adapter_mysql or "db#adapter#mdbatch#"
    vim.g.db_adapter_mariadb = vim.g.db_adapter_mariadb or "db#adapter#mdbatch#"
end

local function is_row(line)
    return line:find("\t", 1, true) ~= nil
end

-- Batch mode escapes special characters with a backslash. Undo that, keeping a
-- printable stand-in for the things a table cell cannot hold.
local escapes = { n = "\n", t = "\t", r = "\r", ["\\"] = "\\" }

local function decode(cell)
    return (cell:gsub("\\(.)", function(char)
        return escapes[char] or ("\\" .. char)
    end))
end

local function encode(value)
    return (value
        :gsub("\\", "\\\\")
        :gsub("|", "\\|")
        :gsub("\n", "\\n")
        :gsub("\t", "\\t")
        :gsub("\r", "\\r"))
end

local function cells_of(line)
    local cells = vim.split(line, "\t", { plain = true })
    for i, cell in ipairs(cells) do
        cells[i] = encode(decode(cell))
    end
    return cells
end

local function render(cells, ncols)
    for i = 1, ncols do
        cells[i] = cells[i] or ""
    end
    return "| " .. table.concat(cells, " | ") .. " |"
end

local function separator(ncols)
    return "|" .. string.rep("---|", ncols)
end

-- Tab-separated rows -> Markdown. Consecutive rows form one table; a row with a
-- different column count, or a repeat of the header, starts the next one, which
-- is how the client separates the result sets of a multi-statement query. Lines
-- without a tab (warnings, "Query OK", errors) are passed through.
function M.convert(lines)
    local out, i = {}, 1
    while i <= #lines do
        if not is_row(lines[i]) then
            out[#out + 1] = lines[i]
            i = i + 1
        else
            local block, ncols = {}, 0
            while i <= #lines and is_row(lines[i]) do
                local cells = cells_of(lines[i])
                if block[1] and (#cells ~= #block[1] or vim.deep_equal(cells, block[1])) then
                    break
                end
                ncols = math.max(ncols, #cells)
                block[#block + 1] = cells
                i = i + 1
            end
            local rows = {}
            for row, cells in ipairs(block) do
                rows[row] = render(cells, ncols)
            end
            table.insert(rows, 2, separator(ncols))
            vim.list_extend(out, md.format(rows))
        end
    end
    return out
end

local function scheme_of(url)
    return url and url:match("^([%a][%w+.-]*):")
end

-- vim-dadbod fires <result file>/DBExecutePost; the file is the buffer's own
-- file, but the name in <amatch> is escaped, so fall back to matching b:db
local function result_buffer(match)
    local path = match:match("^(.*)/DBExecutePost$")
    if not path then
        return
    end
    local buf = vim.fn.bufnr(path, false)
    if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
        return buf
    end
    for _, candidate in ipairs(vim.api.nvim_list_bufs()) do
        local db = vim.b[candidate].db
        if db and db.output == path then
            return candidate
        end
    end
end

vim.api.nvim_create_autocmd("User", {
    group = vim.api.nvim_create_augroup("DadbodMarkdown", { clear = true }),
    pattern = "*DBExecutePost",
    callback = function(args)
        local buf = result_buffer(args.match)
        local db = buf and vim.b[buf].db
        if not db or not M.schemes[scheme_of(db.db_url)] then
            return
        end
        -- the client wrote its output to db.output, but only reloads the buffer
        -- when a window shows it
        local ok, lines = pcall(vim.fn.readfile, db.output)
        lines = ok and lines or vim.api.nvim_buf_get_lines(buf, 0, -1, false)
        local converted = M.convert(lines)
        if vim.deep_equal(lines, converted) then
            return
        end
        local modifiable, readonly = vim.bo[buf].modifiable, vim.bo[buf].readonly
        vim.bo[buf].modifiable, vim.bo[buf].readonly = true, false
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, converted)
        -- the file on disk still holds the raw client output, so keep the
        -- buffer unmodified and let :edit reload it
        vim.bo[buf].modified = false
        vim.bo[buf].modifiable, vim.bo[buf].readonly = modifiable, readonly
    end,
})

return M
