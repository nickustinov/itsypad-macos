// Positions within a GFM table are relative to its source block. Retain the
// original spelling of every surviving cell, including the alignment row.
class MarkdownTable {
    static groups = [
        ["rowAbove", "rowBelow", "deleteRow"],
        ["columnBefore", "columnAfter", "deleteColumn"],
        ["deleteTable"]
    ];

    static line(raw, offset) {
        const pipes = [];
        for (let i = 0; i < raw.length; i++) {
            if (raw[i] === "\\") i++;
            else if (raw[i] === "|") pipes.push(i);
        }
        if (!pipes.length || raw.slice(0, pipes[0]).trim()) pipes.unshift(-1);
        if (pipes.at(-1) === -1 || raw.slice(pipes.at(-1) + 1).trim()) pipes.push(raw.length);
        const cells = [];
        for (let i = 1; i < pipes.length; i++) {
            const left = pipes[i - 1] + 1;
            const value = raw.slice(left, pipes[i]);
            const padding = value.trim() ? value.length - value.trimStart().length : Math.floor(value.length / 2);
            const start = offset + left + padding;
            cells.push({value, start, end: start + value.trim().length});
        }
        return {raw, offset, cells, prefix: raw.slice(0, pipes[0] + 1), suffix: raw.slice(pipes.at(-1))};
    }

    constructor(raw) {
        this.eol = raw.match(/\r\n?|\n/)?.[0] || "\n";
        this.lines = [...raw.matchAll(/[^\r\n]+/g)].map(m => MarkdownTable.line(m[0], m.index));
        this.width = this.lines[0]?.cells.length || 0;
        this.height = this.lines.length - 1;
    }

    row(index) {
        return this.lines[index === 0 ? 0 : index + 1];
    }

    // GFM renders short rows with extra empty cells. Give each a caret
    // without padding the user's file until something is actually typed.
    cell(row, column) {
        const line = this.row(row);
        const existing = line.cells[column];
        if (existing) {
            const left = column === 0 && !line.prefix;
            const right = column === line.cells.length - 1 && !line.suffix;
            // In a borderless row clearing an edge turns the separator
            // into a border. Explicitly delimit the newly empty cell.
            const empty = (left ? "|" : "") + (right ? "|" : "");
            return {...existing, empty};
        }
        const start = line.offset + line.raw.length - line.suffix.length;
        const prefix = (line.suffix ? "" : " ") + "|  ".repeat(column - line.cells.length) + "| ";
        return {start, end: start, prefix, suffix: line.suffix ? " " : ""};
    }

    canEdit(action, row, column) {
        if (row < 0 || column < 0 || row >= this.height || column >= this.width) return false;
        if (action === "deleteTable") return true;
        if (action === "deleteRow") return this.height > 1 && (row !== 0 || this.row(1).cells.length <= this.width);
        if (action === "rowAbove" || action === "rowBelow") return true;
        if (action === "deleteColumn" && this.width < 2) return false;
        return MarkdownTable.groups[1].includes(action) &&
            this.lines.every(line => line.cells.length <= this.width);
    }

    paddedCells(line) {
        const cells = line.cells.map(c => c.value);
        while (cells.length < this.width) cells.push("  ");
        return cells;
    }

    joinCells(line, cells) {
        // A lone cell or a blank outside cell needs an explicit boundary.
        const left = line.prefix || (cells.length === 1 || !cells[0].trim() ? "|" : "");
        const right = line.suffix || (cells.length === 1 || !cells.at(-1).trim() ? "|" : "");
        return left + cells.join("|") + right;
    }

    edit(action, row, column, columnLabel) {
        if (!this.canEdit(action, row, column)) return;
        if (action === "deleteTable") return {text: ""};
        const lines = this.lines.map(line => line.raw);
        if (MarkdownTable.groups[0].includes(action)) {
            // Moving the header into or out of the body must keep the delimiter second.
            const [delimiter] = lines.splice(1, 1);
            if (action === "deleteRow") {
                lines.splice(row, 1);
                if (row === 0) {
                    const promoted = this.row(1);
                    lines[0] = this.joinCells(promoted, this.paddedCells(promoted));
                }
                row = Math.min(row, lines.length - 1);
            } else {
                if (action === "rowBelow") row++;
                lines.splice(row, 0, "|" + "  |".repeat(this.width));
            }
            lines.splice(1, 0, delimiter);
        } else {
            if (action === "columnAfter") column++;
            for (const [i, line] of this.lines.entries()) {
                const cells = this.paddedCells(line);
                if (action === "deleteColumn") cells.splice(column, 1);
                else cells.splice(column, 0, i === 1 ? " --- " : i === 0 ? " " + columnLabel + " " : "  ");
                lines[i] = this.joinCells(line, cells);
            }
            if (action === "deleteColumn") column = Math.min(column, this.width - 2);
        }
        return {text: lines.join(this.eol), row, column};
    }
}
