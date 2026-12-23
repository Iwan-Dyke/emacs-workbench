// Borrow the configured KNOT checkout's numeric solver, without a DOM or a server.
// The parent requests one step at a time. A dropped pipe ends this one animation.
'use strict';
const { isAbsolute, basename } = require('node:path');
const { createInterface } = require('node:readline');

const frames = 55;
function init({ version, solver, points, links, bounds, aspect }) {
  if (version !== 1 || !isAbsolute(solver) || basename(solver) !== 'library_forces.js' ||
      !Array.isArray(points) || points.length % 2 || points.length < 4 ||
      points.length > 8192 || !points.every(v => Number.isFinite(v) && Math.abs(v) <= 1e7) ||
      !Array.isArray(links) || links.length % 2 || links.length > 80000 ||
      !links.every(i => Number.isSafeInteger(i) && i >= 0 && i < points.length / 2) ||
      !Array.isArray(bounds) || bounds.length !== 4 ||
      !bounds.every(v => Number.isFinite(v) && Math.abs(v) <= 1e7) ||
      bounds[0] > bounds[2] || bounds[1] > bounds[3] ||
      !Number.isFinite(aspect) || aspect <= 0) throw Error('invalid input');
  const createForces = require(solver);
  // Give the solver its normalised stage and map each response back to the
  // original world. Never derive camera coordinates from the animated frame.
  const low = bounds.slice(0, 2), high = bounds.slice(2);
  const origin = low.map((v, i) => (v + high[i]) / 2);
  const half = high.map((v, i) => Math.max(100, v - origin[i]));
  const world = Float32Array.from(points, (v, i) => (v - origin[i % 2]) / half[i % 2]);
  const pin = { index: 0, x: world[0], y: world[1] };
  const step = createForces(world, Uint32Array.from(links), { aspect });
  const result = new Array(points.length + 1);
  let frame = 0;
  return () => {
    if (frame >= frames) throw Error('step budget');
    const begin = performance.now();
    // Start the natural spread before holding the selection. A cold drag in
    // KNOT deliberately cancels all pre-existing force on the other records.
    const moving = step(100, frame === 0 ? null : pin);
    result[0] = ++frame;
    result[1] = Math.round((performance.now() - begin) * 1000);
    result[2] = moving && frame < frames ? 1 : 0;
    for (let i = 2; i < world.length; ++i) {
      const v = origin[i % 2] + half[i % 2] * world[i];
      if (!Number.isFinite(v) || Math.abs(v) > 1e7) throw Error('invalid geometry');
      result[i + 1] = Math.round(v);
    }
    return result;
  };
}

function serve() {
  const lines = createInterface({ input: process.stdin, crlfDelay: Infinity });
  const deadline = setTimeout(() => process.exit(1), 15000).unref();
  let run;
  process.stdout.on('error', () => process.exit(1));
  lines.on('line', line => {
    try {
      if (!run) run = init(JSON.parse(line));
      else if (line !== 'next') throw Error('protocol');
      const frame = run();
      process.stdout.write(JSON.stringify(frame) + '\n');
      if (!frame[2]) {
        clearTimeout(deadline);
        lines.close();
        process.stdin.destroy();
      }
    } catch {
      process.exit(1);
    }
  });
}
if (require.main === module) serve();
else module.exports = init;
