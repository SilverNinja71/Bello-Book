// The part of BelloBook's web clipper that runs as JavaScript.
//
// Templates are rendered by knap, the template engine Obsidian Web Clipper itself uses, so a
// template written for the extension gives the same note here. This file is the thin layer
// around it: it takes one request as JSON text and gives one answer as JSON text, which is all
// the Swift side (Parchment/Browser/ClipScriptEngine.swift) has to know about.
//
// `node build.mjs` bundles this file with knap into Parchment/Browser/ClipEngineBundle.swift.
//
// The functions marked "from Obsidian Web Clipper" are taken from its source
// (github.com/obsidianmd/obsidian-clipper, MIT licence) so that schema.org variables, CSS
// selector variables and Interpreter prompts behave exactly as they do there.

import dayjs from 'dayjs';
import { createEngine, standardFilters } from 'knap';

// ---- Variables --------------------------------------------------------------------------

// From Obsidian Web Clipper (src/utils/shared.ts).
function addSchemaOrgDataToVariables(schemaData, variables, prefix = '') {
	if (Array.isArray(schemaData)) {
		schemaData.forEach((item, index) => {
			if (!item || typeof item !== 'object') return;
			if (item['@type']) {
				if (Array.isArray(item['@type'])) {
					item['@type'].forEach((type) => {
						addSchemaOrgDataToVariables(item, variables, `@${type}:`);
					});
				} else {
					addSchemaOrgDataToVariables(item, variables, `@${item['@type']}:`);
				}
			} else {
				addSchemaOrgDataToVariables(item, variables, `[${index}]:`);
			}
		});
	} else if (typeof schemaData === 'object' && schemaData !== null) {
		const objectKey = `{{schema:${prefix.replace(/\.$/, '')}}}`;
		variables[objectKey] = JSON.stringify(schemaData);

		Object.entries(schemaData).forEach(([key, value]) => {
			if (key === '@type') return;

			const variableKey = `{{schema:${prefix}${key}}}`;
			if (typeof value === 'string' || typeof value === 'number' || typeof value === 'boolean') {
				variables[variableKey] = String(value);
			} else if (Array.isArray(value)) {
				variables[variableKey] = JSON.stringify(value);
				value.forEach((item, index) => {
					addSchemaOrgDataToVariables(item, variables, `${prefix}${key}[${index}].`);
				});
			} else if (typeof value === 'object' && value !== null) {
				addSchemaOrgDataToVariables(value, variables, `${prefix}${key}.`);
			}
		});
	}
}

// From Obsidian Web Clipper (src/utils/resolver.ts).
function resolveSchemaVariable(name, variables) {
	const schemaKey = name.startsWith('schema:') ? name.slice('schema:'.length) : name;
	const arrayMatch = schemaKey.match(/^(.*?)\[(\*|\d+)\](?:\.(.*))?$/);

	if (arrayMatch) {
		const [, arrayKey, indexOrStar, propertyPath] = arrayMatch;
		const rawValue = resolveSchemaKey(arrayKey, variables);
		if (rawValue === undefined) return undefined;

		const parsed = parseSchemaArray(rawValue);
		if (!Array.isArray(parsed)) return undefined;

		if (indexOrStar === '*') {
			return propertyPath
				? parsed.map(item => getNestedValue(item, propertyPath)).filter(value => value != null)
				: parsed;
		}

		const item = parsed[Number.parseInt(indexOrStar, 10)];
		if (item === undefined) return undefined;
		return propertyPath ? getNestedValue(item, propertyPath) : item;
	}

	const rawValue = resolveSchemaKey(schemaKey, variables);
	return rawValue === undefined ? undefined : parseSchemaValue(rawValue);
}

function resolveSchemaKey(schemaKey, variables) {
	const name = `schema:${schemaKey}`;
	const wrappedValue = variables[`{{${name}}}`];
	if (wrappedValue !== undefined) return wrappedValue;
	if (variables[name] !== undefined) return variables[name];

	// Shorthand: schema:author finds schema:@Article:author.
	if (!schemaKey.includes('@')) {
		const matchingKey = Object.keys(variables).find(key =>
			key.includes('@') && key.endsWith(`:${schemaKey}}}`));
		if (matchingKey) return variables[matchingKey];
	}

	return undefined;
}

function parseSchemaArray(value) {
	if (typeof value === 'string' && value.trim().match(/^(?:\d+\.|[-*•]\s)/m)) {
		return value
			.split(/(?=\d+\.|[-*•]\s)/)
			.map(item => item.replace(/^(?:\d+\.|[-*•])\s*/, '').trim())
			.filter(Boolean);
	}
	return parseSchemaValue(value);
}

function parseSchemaValue(value) {
	if (typeof value === 'string' && (value.startsWith('[') || value.startsWith('{'))) {
		try {
			return JSON.parse(value);
		} catch {
			// Not JSON after all: use the text.
		}
	}
	return value;
}

function getNestedValue(obj, path) {
	if (!path || !obj) return undefined;

	const keys = path.split('.');
	return keys.reduce((value, key) => {
		if (value === undefined || value === null) return undefined;

		if (key.includes('[') && key.includes(']')) {
			const match = key.match(/^([^\[]*)\[([^\]]+)\]/);
			if (match) {
				const [, arrayKey, indexStr] = match;
				const baseValue = arrayKey ? value[arrayKey] : value;
				if (Array.isArray(baseValue)) {
					return baseValue[parseInt(indexStr, 10)];
				}
				if (baseValue && typeof baseValue === 'object') {
					return baseValue[indexStr.replace(/^["']|["']$/g, '')];
				}
				return undefined;
			}
		}

		return value[key];
	}, obj);
}

// ---- Interpreter prompts ------------------------------------------------------------------

// From Obsidian Web Clipper (src/utils/template-compiler.ts). {{"a prompt"}} and
// {{model}} belong to the extension's Interpreter, which asks an AI model. BelloBook has no
// Interpreter, so, as in the extension with the Interpreter switched off, they come out empty.
function readTemplateExpression(text, start) {
	let index = start + 2;
	const trimLeft = text[index] === '-';
	if (trimLeft) index++;
	const expressionStart = index;
	let quote = null;
	let escaped = false;

	while (index < text.length - 1) {
		const char = text[index];
		if (quote) {
			if (escaped) {
				escaped = false;
			} else if (char === '\\') {
				escaped = true;
			} else if (char === quote) {
				quote = null;
			}
			index++;
			continue;
		}

		if (char === '"' || char === "'") {
			quote = char;
			index++;
			continue;
		}

		if (char === '}' && text[index + 1] === '}') {
			const trimRight = text[index - 1] === '-';
			return {
				end: index + 2,
				expression: text.slice(expressionStart, trimRight ? index - 1 : index),
				trimLeft,
				trimRight,
			};
		}

		index++;
	}

	return null;
}

function isInterpreterExpression(expression) {
	const value = expression.trim();
	if (/^(modelProvider|modelId|model)(?:\s*\|\s*([\s\S]*))?$/.test(value)) return true;

	const promptExpression = value.startsWith('prompt:') ? value.slice('prompt:'.length).trimStart() : value;
	const quote = promptExpression[0];
	if (quote !== '"' && quote !== "'") return false;

	let closingQuote = -1;
	let escaped = false;
	for (let index = 1; index < promptExpression.length; index++) {
		const char = promptExpression[index];
		if (escaped) {
			escaped = false;
		} else if (char === '\\') {
			escaped = true;
		} else if (char === quote) {
			closingQuote = index;
			break;
		}
	}
	if (closingQuote === -1) return false;

	const remainder = promptExpression.slice(closingQuote + 1).trim();
	return !remainder || remainder.startsWith('|');
}

/** The template with each Interpreter expression swapped for a variable that is empty. */
function withoutInterpreter(text, variables) {
	const empties = {};
	let count = 0;
	let cursor = 0;
	let searchFrom = 0;
	let template = '';

	while (searchFrom < text.length) {
		const start = text.indexOf('{{', searchFrom);
		if (start === -1) break;
		const parsed = readTemplateExpression(text, start);
		if (!parsed) break;
		if (!isInterpreterExpression(parsed.expression)) {
			searchFrom = start + 2;
			continue;
		}

		let key;
		do {
			key = `__bellobook_interpreter_${count++}`;
		} while (key in variables || key in empties);

		template += text.slice(cursor, start);
		template += `{{${parsed.trimLeft ? '-' : ''}${key}${parsed.trimRight ? '-' : ''}}}`;
		empties[key] = '';
		cursor = parsed.end;
		searchFrom = parsed.end;
	}

	template += text.slice(cursor);
	return { template, empties };
}

// ---- The engine ---------------------------------------------------------------------------

/** HTML the page has already turned into Markdown, for the `markdown` filter. */
let markdownOf = {};

// The extension's `markdown` filter converts HTML with a DOM, which this engine doesn't have.
// The page does that work while it is being read (see PageExtractorScript.swift) and sends
// the results along; HTML it never saw is left as it is.
const markdown = (value) => {
	const convert = (html) => (typeof html === 'string' && Object.prototype.hasOwnProperty.call(markdownOf, html) ? markdownOf[html] : html);
	if (typeof value === 'string' && value.startsWith('[')) {
		try {
			const list = JSON.parse(value);
			if (Array.isArray(list)) return list.map(convert);
		} catch {
			// One piece of HTML that happens to start with a bracket.
		}
	}
	return convert(value);
};
markdown.metadata = {};

// As in the extension: a text-fragment link points at the page being clipped.
const fragmentLink = (value, param, filterContext) => {
	const combined = [param, filterContext?.context?.currentUrl].filter(Boolean).join(':');
	return standardFilters.fragment_link(value, combined, filterContext);
};
fragmentLink.metadata = {};

const engine = createEngine({
	filters: { ...standardFilters, markdown, fragment_link: fragmentLink },
});

/** What a {{selector:…}} variable gives: nothing found is '', otherwise the list of matches. */
function resolveSelector(name, selectors) {
	if (!Object.prototype.hasOwnProperty.call(selectors, name)) return undefined;
	const found = selectors[name];
	return Array.isArray(found) && found.length === 0 ? '' : found;
}

function describe(problem) {
	return problem.line ? `Line ${problem.line}: ${problem.message}` : problem.message;
}

async function renderOne(text, shared, request) {
	const currentUrl = String(request.url || '').replace(/#:~:text=[^&]+(&|$)/, '');
	const { template, empties } = withoutInterpreter(text, shared);
	const variables = { ...shared };
	for (const [key, value] of Object.entries(empties)) variables[key] = value;

	const result = await engine.render(template, {
		variables,
		context: { currentUrl },
		resolveVariable: async (name) => {
			if (name.startsWith('selector:') || name.startsWith('selectorHtml:')) {
				return resolveSelector(name, request.selectors || {});
			}
			if (name.startsWith('schema:')) return resolveSchemaVariable(name, variables);
			return undefined;
		},
	});
	return { output: result.output, problems: [...result.errors, ...result.warnings].map(describe) };
}

async function render(request) {
	const shared = {};
	for (const [name, value] of Object.entries(request.variables || {})) shared[`{{${name}}}`] = value;
	if (request.schema) {
		try {
			addSchemaOrgDataToVariables(JSON.parse(request.schema), shared);
		} catch {
			// A page's structured data is often broken; the clip goes ahead without it.
		}
	}
	markdownOf = request.markdown || {};

	const outputs = [];
	const problems = [];
	for (const text of request.templates || []) {
		const rendered = await renderOne(String(text), shared, request);
		outputs.push(rendered.output);
		problems.push(rendered.problems);
	}
	return { outputs, problems };
}

/** Every {{selector:…}} and {{selectorHtml:…}} the templates use, wherever it appears. */
function selectors(request) {
	const found = [];
	const visit = (node) => {
		if (Array.isArray(node)) {
			node.forEach(visit);
		} else if (node && typeof node === 'object') {
			if (node.type === 'identifier' && typeof node.name === 'string' &&
				(node.name.startsWith('selector:') || node.name.startsWith('selectorHtml:')) &&
				!found.includes(node.name)) {
				found.push(node.name);
			}
			Object.values(node).forEach(visit);
		}
	};
	for (const text of request.templates || []) {
		visit(engine.parse(withoutInterpreter(String(text), {}).template).ast);
	}
	return found;
}

/** A property typed as a date, written the way Obsidian reads it. From src/utils/shared.ts. */
function formatDate(request) {
	const parsed = dayjs(request.value);
	if (!parsed.isValid()) return { value: request.value };
	return { value: parsed.format(request.type === 'date' ? 'YYYY-MM-DD' : 'YYYY-MM-DDTHH:mm:ssZ') };
}

// ---- The door the app comes in by ---------------------------------------------------------
//
// Rendering is asynchronous inside knap, but nothing in it waits on the outside world, so the
// answer is ready as soon as the engine is given a moment to finish. The app therefore asks in
// two steps: `start` begins the work, and `take` (a separate call) collects the answer.

let answer = null;

globalThis.BelloClip = {
	start(name, requestText) {
		answer = null;
		const jobs = { render, selectors, formatDate };
		let work;
		try {
			work = Promise.resolve(jobs[name](JSON.parse(requestText)));
		} catch (error) {
			work = Promise.reject(error);
		}
		work.then(
			(value) => { answer = JSON.stringify({ ok: value }); },
			(error) => { answer = JSON.stringify({ error: String(error && error.message ? error.message : error) }); },
		);
		return true;
	},
	take() {
		const taken = answer;
		answer = null;
		return taken;
	},
};
