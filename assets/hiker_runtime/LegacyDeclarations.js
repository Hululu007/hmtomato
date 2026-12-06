// Repair declaration forms accepted by the Android rule engine only when WebKit rejects them.
function repairRuleDeclarations(source, parser) {
    const collisions = [];
    class LegacyParser extends parser.Parser {
        raiseRecoverable(position, message) {
            const duplicate = /^Identifier '(.+)' has already been declared$/.exec(message);
            if (!duplicate) return super.raiseRecoverable(position, message);
            collisions.push({position, name: duplicate[1]});
        }
    }

    for (let pass = 0; pass < 8; pass++) {
        collisions.length = 0;
        let root;
        try { root = LegacyParser.parse(source, {ecmaVersion: "latest"}); }
        catch { return null; }
        const collision = collisions[0];
        if (!collision) return source;

        let ancestry;
        const find = (node, parents) => {
            if (!node || typeof node.type !== "string" || node.start > collision.position ||
                node.end <= collision.position) return;
            if (node.type === "Identifier" && node.start === collision.position) {
                ancestry = parents;
                return;
            }
            for (const child of Object.values(node)) {
                if (Array.isArray(child)) {
                    for (const item of child) find(item, [...parents, node]);
                } else if (child && typeof child === "object") find(child, [...parents, node]);
                if (ancestry) return;
            }
        };
        find(root, []);
        const index = ancestry?.findLastIndex(node => node.type === "VariableDeclaration") ?? -1;
        if (index < 1) return null;
        const declaration = ancestry[index];
        const container = ancestry[index - 1];
        const scope = ancestry[index - 2];
        if (declaration.declarations.length !== 1) return null;
        const {id, init} = declaration.declarations[0];
        let replacement;
        if (declaration.kind !== "var" && scope?.body === container &&
            scope.params?.some(p => p.type === "Identifier" && p.name === collision.name)) {
            replacement = "var";
        } else if (init && id.type === "Identifier" && id.name === collision.name &&
                   (container.type === "Program" || container.type === "BlockStatement" ||
                    container.type === "SwitchCase")) {
            replacement = " ".repeat(declaration.kind.length);
        } else return null;
        source = source.slice(0, declaration.start) + replacement +
            source.slice(declaration.start + declaration.kind.length);
    }
    return null;
}


// Rhino keeps script-level lexical declarations in the shared rule scope after require returns.
function ruleDependencyBindings(source, parser) {
    let program;
    try { program = parser.parse(source, {ecmaVersion: "latest"}); }
    catch { return []; }
    const names = [];
    const collect = item => {
        if (!item) return;
        switch (item.type) {
        case "Identifier": names.push(item.name); break;
        case "ObjectPattern": item.properties.forEach(p => collect(p.value ?? p.argument)); break;
        case "ArrayPattern": item.elements.forEach(collect); break;
        case "AssignmentPattern": collect(item.left); break;
        case "RestElement": collect(item.argument); break;
        }
    };
    for (const statement of program.body) {
        if (statement.type === "VariableDeclaration" && statement.kind !== "var") {
            for (const declaration of statement.declarations) collect(declaration.id);
        } else if (statement.type === "ClassDeclaration") collect(statement.id);
    }
    return names.filter(name => /^[$_\p{ID_Start}][$_\u200c\u200d\p{ID_Continue}]*$/u.test(name));
}


// Older Rhino accepted a declaration directly after an if or else.
function repairRuleSingleStatements(source, parser) {
    const padding = [];
    const chars = source.split("");
    let tokens;
    for (let attempt = 0; attempt < 16; attempt++) {
        try {
            tokens = [...parser.tokenizer(chars.join(""), {ecmaVersion: "latest"})];
            break;
        } catch (error) {
            if (!/[\u200c\u200d]/u.test(chars[error.pos] ?? "")) return source;
            chars[error.pos] = " ";
            padding.push(error.pos);
        }
    }
    if (!tokens) return source;
    const edits = [];
    for (let i = 1; i < tokens.length; i++) {
        const token = tokens[i];
        if (token.type.label !== "name" || token.value !== "let" ||
            tokens[i + 1]?.type.label !== "name") continue;
        const previous = tokens[i - 1].type.label;
        let conditional = previous === "else";
        if (previous === ")") {
            let depth = 1;
            let j = i - 2;
            for (; j >= 0 && depth; j--) {
                if (tokens[j].type.label === ")") depth++;
                if (tokens[j].type.label === "(") depth--;
            }
            conditional = tokens[j]?.type.label === "if";
        }
        if (conditional) edits.push(token.start);
    }
    for (const at of edits) chars.splice(at, 3, "v", "a", "r");
    return edits.length || padding.length ? chars.join("") : source;
}


// Android's Rhino exposes lexical bindings from a direct eval to its caller.
// Limit the compatibility rewrite to static declaration prefixes and following uses in the same block.
function repairRuleEvalBindings(source, parser) {
    let program;
    try { program = parser.parse(source, {ecmaVersion: "latest"}); }
    catch { return source; }
    const edits = [];
    const visit = node => {
        if (!node || typeof node.type !== "string") return;
        const statements = Array.isArray(node.body) ? node.body : [];
        if (statements.some(statement => statement.directive === "use strict")) return;
        for (let i = 0; i + 1 < statements.length; i++) {
            const statement = statements[i];
            const call = statement.type === "ExpressionStatement" ? statement.expression : null;
            if (call?.type !== "CallExpression" || call.callee.type !== "Identifier" ||
                call.callee.name !== "eval" || call.arguments.length !== 1) continue;
            let prefix = call.arguments[0];
            while (prefix.type === "BinaryExpression" && prefix.operator === "+") prefix = prefix.left;
            if (prefix.type !== "Literal" || typeof prefix.value !== "string") continue;
            const match = /^(\s*)(?:let|const)\s+([$_\p{ID_Start}][$_\p{ID_Continue}]*)\s*=/u.exec(prefix.value);
            if (!match) continue;
            const tail = source.slice(statement.end, statements[statements.length - 1].end);
            if (!tail.includes(match[2])) continue;
            const keyword = /^(["']\s*)(let|const)\s/u.exec(source.slice(prefix.start, prefix.end));
            if (keyword) edits.push([prefix.start + keyword[1].length, keyword[2].length]);
        }
        for (const child of Object.values(node)) {
            if (Array.isArray(child)) child.forEach(visit);
            else visit(child);
        }
    };
    visit(program);
    for (const [start, length] of edits.sort((a, b) => b[0] - a[0]))
        source = source.slice(0, start) + "var" + source.slice(start + length);
    return source;
}
