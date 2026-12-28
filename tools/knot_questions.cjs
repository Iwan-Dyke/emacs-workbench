/* One Questions interaction on an immutable Library snapshot, over private pipes.
 * Only load the configured KNOT package. Never import from the data directory.
 * KNOT owns qualification, term identity, joins, result limits and evidence groups.
 */
'use strict';
const path = require('node:path');
const fs = require('node:fs');
const contract = 'knot.text/1';
class Incompatible extends Error {}

function engines(directory) {
  let api;
  try {
    api = require(path.join(directory, 'text_client.js'));
  } catch {
    throw new Incompatible();
  }
  const supports = (object, names) => names.every(name => typeof object?.[name] === 'function');
  if (api?.contract !== contract || typeof api.select !== 'function' ||
      !supports(api.questions, ['create', 'objectKey', 'verb', 'passage', 'findChoices']) ||
      !supports(api.pattern, ['valid', 'remove', 'preset', 'matchesReview']) ||
      !Number.isSafeInteger(api.pattern.maxSteps)) throw new Incompatible();
  return api;
}

// Term identity and matching come from KNOT. Format display names independently.
function labels(Q, model, ask) {
  function term(field, {claim}) {
    if (field === 'predicate') return {key: claim.predicate, name: Q.verb(claim.predicate)};
    const value = claim[field];
    if (value.literal) {
      const kind = value.language || value.datatype?.split(/[#/]/).at(-1);
      return {key: Q.objectKey(value), name: ['“' + (value.value ?? value.id) + '”', kind].filter(Boolean).join(' · ')};
    }
    const record = model.terms[value.id];
    return {key: value.id, name: record?.title || value.label || value.id,
      hints: [...(record?.aliases || []), ...(record?.types || [])]};
  }

  function options(field, rows) {
    const values = new Map();
    for (const row of rows) {
      const item = term(field, row);
      if (!values.has(item.key)) values.set(item.key, {...item, count: 0});
      values.get(item.key).count++;
    }
    const classes = new Map();
    const names = new Set(), repeated = new Set();
    for (const {name, key, count} of values.values()) {
      if (names.has(name)) repeated.add(name);
      names.add(name);
      if (field === 'predicate' || ask !== 'claims') continue;
      for (const type of model.query_types[key] || []) {
        if (!classes.has(type)) classes.set(type, {key: '@' + type, name: 'Any ' + type, count: 0});
        classes.get(type).count += count;
      }
    }
    for (const item of values.values()) {
      if (repeated.has(item.name)) item.name += ' · ' + item.key;
    }
    const sorted = map => [...map.values()].sort((a, b) => a.name.localeCompare(b.name));
    return sorted(classes).concat(sorted(values));
  }

  return {term, options};
}

function describe({Q, P, data, term, spec, encoded, update}) {
  const {ask, steps = []} = spec;
  function name(field, key, fallback) {
    if (!key) return fallback;
    if (key.startsWith('@')) return 'Any ' + key.slice(1);
    const row = data.example(field, key);
    return row ? term(field, row).name : 'Unavailable ' + field;
  }
  const start = slot => slot ? 'Step ' + slot : 'Start';
  const fieldAt = slot => !slot || steps[slot - 2]?.reverse ? 'subject' : 'object';
  const pathPreset = ask === 'decisions';
  const reply = {
    version: 1, ask, spec: encoded, record: spec.record, review: spec.review, origin: spec.origin,
    subject: name('subject', spec.subject, pathPreset ? 'Any decision maker' : 'Any subject'),
    predicate: pathPreset ? 'made → is about → depends on' :
      ask === 'dependencies' ? 'depends on' : name('predicate', spec.predicate, 'Any relationship'),
    object: name('object', spec.object, pathPreset ? 'Any dependency' : 'Any result'),
    steps: steps.map(({from, predicate, target, reverse}, i) => {
      const kept = P.remove(steps, i + 2);
      return {from: start(from), predicate: Q.verb(predicate), reverse,
        target: name(fieldAt(i + 2), target, 'Any result'),
        dropped: steps.length - kept.length, remove: update({steps: kept.length ? kept : undefined})};
    }),
    add: ask === 'claims' && steps.length + 1 < P.maxSteps,
    edit: (ask === 'dependencies' || pathPreset) ? JSON.stringify(P.preset(spec)) : undefined
  };

  return {reply, name, start, fieldAt, pathPreset};
}

function offsetFor(page, total, size) {
  return Math.min(page * size, Math.max(0, Math.floor((total - 1) / size) * size));
}

// A picker enumerates bindings, never a sample of the first 500 completed paths.
function choices({Q, P, data, spec, update, replace, options},
                 {reply, name, start, fieldAt, pathPreset}, picker, search, page) {
  const {steps = []} = spec;
  const [field, index, source] = picker.split('/');
  const i = Number(index);
  let items, chosen, change;
  const updateField = key => update({[field]: key || undefined});
  let clear = updateField('');
  let heading = 'Choose ' + field;
  if (field === 'review' || field === 'origin') {
    items = (field === 'review' ? ['Accepted', 'Unreviewed'] : ['Explicit', 'Inferred'])
      .map(key => ({key, name: key}));
    change = updateField;
    chosen = spec[field];
  } else if (['subject', 'predicate', 'object'].includes(field)) {
    const open = {...spec, [field]: ''};
    const rows = pathPreset ? data.plan(P.preset(open)).choices().rows[field === 'subject' ? 0 : 2]
      : steps.length ? data.plan(open).choices().rows[0] : data.run(open).rows;
    items = options(field, rows);
    chosen = spec[field];
    change = updateField;
    heading = {subject: 'Choose a subject', predicate: 'Choose a relationship', object: 'Choose a result'}[field];
  } else if (field === 'target') {
    const next = steps.slice();
    next[i] = {...next[i], target: undefined};
    items = options(fieldAt(i + 2), data.plan({...spec, steps: next}).choices().rows[i + 1]);
    chosen = steps[i].target;
    change = key => replace(i, {target: key || undefined});
    clear = change('');
    heading = 'Choose the result of step ' + (i + 2);
  } else if (field === 'via' && i >= 0 && i <= steps.length && i + 2 <= P.maxSteps) {
    const {nodes} = data.plan({...spec, steps: steps.slice(0, i)}).choices();
    const from = Number(source ?? steps[i]?.from ?? i + 1);
    const keys = nodes[from];
    reply.slots = nodes.map((set, slot) => ({
      label: start(slot) + (set.size === 1 ? ' · ' + name(fieldAt(slot), [...set][0]) : ''),
      picker: 'via/' + i + '/' + slot, selected: slot === from
    }));
    items = [];
    const filtered = data.all.filter(row => P.matchesReview(row, spec));
    for (const reverse of [false, true]) {
      const rows = filtered.filter(({claim}) =>
        keys.has(reverse ? Q.objectKey(claim.object) : claim.subject.id));
      for (const item of options('predicate', rows)) {
        items.push({...item, key: (reverse ? '<' : '>') + item.key,
          name: (reverse ? 'Incoming ← ' : 'Outgoing → ') + item.name});
      }
    }
    change = key => replace(i, {from, predicate: key.slice(1), reverse: key.startsWith('<')});
    chosen = steps[i] && (steps[i].reverse ? '<' : '>') + steps[i].predicate;
    clear = undefined;
    heading = steps[i] ? 'Edit condition' : 'Add a condition';
  } else throw Error();
  const found = Q.findChoices(items, search);
  const offset = offsetFor(page, found.length, 20);
  return {...reply, heading, clear, total: found.length, offset,
    choices: found.slice(offset, offset + 20).map(({key, name, count}) =>
      ({name, key, count, selected: chosen === key, spec: change(key)}))};
}

function answer(Q, reply, {rows, partial, width = 1}, page) {
  const total = rows.length / width;
  const offset = offsetFor(page, total, 12);
  // Use KNOT's exact locator identity. Missing offsets cannot establish a count.
  const locations = new Set(rows.flatMap(row => row.pins.map(Q.passage)));
  const passages = locations.has(null) ? undefined : locations.size;
  return {...reply, total, offset, partial, width, passages,
    rows: rows.slice(offset * width, (offset + 12) * width).map(({claim, pins, path, step, group}) => ({
      id: claim.id, verb: Q.verb(claim.predicate),
      pins: pins.map(pin => claim.evidence.indexOf(pin)), path, step, group
    }))};
}

function present(directory, {version, model, spec: encoded, picker, search = '', page = 0}) {
  if (version !== 1 || !path.isAbsolute(directory)) throw Error();
  const {questions: Q, pattern: P, select} = engines(directory);
  const spec = JSON.parse(encoded);
  const {ask, steps = []} = spec;
  if (!['claims','dependencies','decisions','shared','earlier','citing','about'].includes(ask)
      || (spec.steps && (ask !== 'claims' || !P.valid(steps)))
      || !Number.isSafeInteger(page) || page < 0) throw Error();
  const data = Q.create(model);
  const update = (patch) => JSON.stringify({...spec, ...patch});
  const replace = (i, patch) => {
    const next = steps.slice();
    next[i] = {...next[i], ...patch};
    return update({steps: next});
  };

  const context = {Q, P, data, spec, encoded, update, replace, ...labels(Q, model, ask)};
  const view = describe(context);
  if (picker === 'sparql') {
    return {...view.reply, sparql: select(spec)};
  }
  if (picker) return choices(context, view, picker, search, page);
  return answer(Q, view.reply, data.run(spec), page);
}

if (require.main === module) {
  try {
    const request = JSON.parse(fs.readFileSync(0, 'utf8'));
    process.stdout.write(JSON.stringify(present(process.argv[2], request)));
  } catch (failure) {
    const error = failure instanceof Incompatible ? 'Questions requires KNOT ' + contract + '.'
      : 'Questions unavailable. Check KNOT and Node versions.';
    process.stdout.write(JSON.stringify({version: 1, error}));
  }
}
module.exports = {present};
