// Runs the rules generated from spec.yaml in the Firestore emulator.
// Started by tool/test_rules.sh, which sets FIRESPEC_RULES (the rules file)
// and FIRESPEC_UPDATE (full | changed).
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  Bytes,
  GeoPoint,
  Timestamp,
  deleteDoc,
  doc,
  getDoc,
  setDoc,
  updateDoc,
} from 'firebase/firestore';

const rulesFile = process.env.FIRESPEC_RULES;
const updateMode = process.env.FIRESPEC_UPDATE ?? 'full';
if (!rulesFile) throw new Error('FIRESPEC_RULES is not set');

let env;
let db; // signed in
let anon; // not signed in

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-firespec',
    firestore: { rules: readFileSync(rulesFile, 'utf8') },
  });
  db = env.authenticatedContext('alice').firestore();
  anon = env.unauthenticatedContext().firestore();
});
after(async () => env?.cleanup());
beforeEach(async () => {
  await env.clearFirestore();
  // Every write below starts as a create; make sure nothing is left over.
  await env.withSecurityRulesDisabled(async (ctx) => {
    const left = await getDoc(doc(ctx.firestore(), 'items/i1'));
    if (left.exists()) throw new Error('items/i1 survived clearFirestore');
  });
});

/** An item with every field set to a valid value. */
function fullItem() {
  return {
    name: 'apple',
    count: 3,
    price: 1.5,
    active: true,
    createdAt: Timestamp.now(),
    location: new GeoPoint(35.6, 139.7),
    owner: doc(db, 'items/other'),
    blob: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])),
    tags: ['x', 'y'],
    colors: ['red'],
    kind: 'a',
    note: 'hello',
    seenAt: null,
    meta: { level: 1, inner: { deep: true } },
    extra: { k: 'v' },
    anything: [1, 'two', { three: 3 }],
  };
}

/** Only the required fields; nullable `note` is null. */
function minimalItem() {
  const { colors, seenAt, extra, anything, ...rest } = fullItem();
  return { ...rest, note: null, meta: { level: 0 } };
}

const item = (data) => setDoc(doc(db, 'items/i1'), data);
const without = (key) => {
  const d = fullItem();
  delete d[key];
  return d;
};
const withValue = (key, value) => ({ ...fullItem(), [key]: value });

describe('accepted', () => {
  test('an item with every field', () => assertSucceeds(item(fullItem())));
  test('an item with only the required fields', () =>
    assertSucceeds(item(minimalItem())));
  test('an integer in a number field', () =>
    assertSucceeds(item(withValue('price', 2))));
  test('a string at the length limits (1 and 10)', async () => {
    await assertSucceeds(item(withValue('name', 'a')));
    await assertSucceeds(item(withValue('name', '0123456789')));
  });
  test('maxLength counts Japanese characters, not bytes', () =>
    assertSucceeds(item(withValue('name', 'あいうえおかきくけこ'))));
  test('an integer at the limits (0 and 100)', async () => {
    await assertSucceeds(item(withValue('count', 0)));
    await assertSucceeds(item(withValue('count', 100)));
  });
  test('reading an item', async () => {
    await env.withSecurityRulesDisabled((ctx) =>
      setDoc(doc(ctx.firestore(), 'items/i1'), fullItem()),
    );
    await assertSucceeds(getDoc(doc(db, 'items/i1')));
  });
  test('a valid update and a delete', async () => {
    await item(fullItem());
    await assertSucceeds(updateDoc(doc(db, 'items/i1'), { count: 4 }));
    await assertSucceeds(deleteDoc(doc(db, 'items/i1')));
  });
  test('a comment in the subcollection when signed in', () =>
    assertSucceeds(setDoc(doc(db, 'items/i1/comments/c1'), { text: 'hi' })));
  test('a recursive object: the level that recurses is only a map', () =>
    assertSucceeds(
      setDoc(doc(db, 'nodes/n1'), {
        label: 'root',
        child: { label: 'a', child: { anything: 1 } },
      }),
    ));
  test('a 100-field schema compiles (the && chain is grouped)', () =>
    assertSucceeds(setDoc(doc(db, 'wide/w1'), { f0: 'a', f50: 'b', f99: 'c' })));
  test('nesting beyond 10 levels is only checked as a map', () => {
    // deep.n = L1 ... L10; L10.n is past the limit, so its contents pass.
    let n = { v: 10, n: { notChecked: 'x' } };
    for (let i = 9; i >= 1; i--) n = { v: i, n };
    return assertSucceeds(setDoc(doc(db, 'deep/d1'), { n }));
  });
});

describe('rejected', () => {
  // Wrong type.
  test('type: string in an integer field', () =>
    assertFails(item(withValue('count', '3'))));
  test('type: float in an integer field', () =>
    assertFails(item(withValue('count', 1.5))));
  test('type: string in a boolean field', () =>
    assertFails(item(withValue('active', 'true'))));
  test('type: string in a timestamp field', () =>
    assertFails(item(withValue('createdAt', '2026-01-01T00:00:00Z'))));
  test('type: map in a geopoint field', () =>
    assertFails(item(withValue('location', { latitude: 1, longitude: 2 }))));
  test('type: string in a reference field', () =>
    assertFails(item(withValue('owner', 'items/other'))));
  test('type: string in a bytes field', () =>
    assertFails(item(withValue('blob', 'AQID'))));
  test('type: string in a list field', () =>
    assertFails(item(withValue('tags', 'x'))));
  test('type: list in a map field', () =>
    assertFails(item(withValue('extra', ['v']))));
  test('type: wrong type inside a nested map', () =>
    assertFails(item(withValue('meta', { level: 'one' }))));
  test('type: wrong type two levels down', () =>
    assertFails(item(withValue('meta', { level: 1, inner: { deep: 1 } }))));
  test('type: wrong type at the 10th nested level', () => {
    let n = { v: 'ten' };
    for (let i = 9; i >= 1; i--) n = { v: i, n };
    return assertFails(setDoc(doc(db, 'deep/d1'), { n }));
  });
  // Missing required field.
  test('required: name missing', () => assertFails(item(without('name'))));
  test('required: nullable note missing', () =>
    assertFails(item(without('note'))));
  test('required: missing inside a nested map', () =>
    assertFails(item(withValue('meta', { inner: { deep: true } }))));
  // Field not in the spec.
  test('extra: unknown top-level field', () =>
    assertFails(item(withValue('id', 'i1'))));
  test('type: wrong type in the last group of a long chain', () =>
    assertFails(setDoc(doc(db, 'wide/w1'), { f99: 1 })));
  test('extra: unknown field in a nested map', () =>
    assertFails(item(withValue('meta', { level: 1, other: 2 }))));
  // Enum.
  // What the generated toFirestore() writes with the default
  // FirespecEncoder: a reference as its path string and a geopoint as a
  // plain {latitude, longitude} map. The rules want real SDK values.
  test('default encoder: path string and plain geopoint are denied', () =>
    assertFails(
      item({
        ...fullItem(),
        owner: 'items/other',
        location: { latitude: 35.6, longitude: 139.7 },
      }),
    ));
  test('enum: value outside the list', () =>
    assertFails(item(withValue('kind', 'c'))));
  test('enum: list item outside the list', () =>
    assertFails(item(withValue('colors', ['red', 'green']))));
  // Null where null is not allowed.
  test('null: in a required non-null field', () =>
    assertFails(item(withValue('name', null))));
  test('null: in an optional non-null field', () =>
    assertFails(item(withValue('colors', null))));
  // Limits.
  test('minLength', () => assertFails(item(withValue('name', ''))));
  test('maxLength', () => assertFails(item(withValue('name', '01234567890'))));
  test('minimum', () => assertFails(item(withValue('count', -1))));
  test('maximum', () => assertFails(item(withValue('count', 101))));
  test('exclusiveMinimum', () => assertFails(item(withValue('price', 0))));
  // Access.
  test('access: a collection without x-firestore-rules is closed', async () => {
    await assertFails(setDoc(doc(db, 'closed/c1'), { x: 'ok' }));
    await assertFails(getDoc(doc(db, 'closed/c1')));
  });
  test('access: x-firestore-rules write condition (not signed in)', () =>
    assertFails(setDoc(doc(anon, 'items/i1/comments/c1'), { text: 'hi' })));
  test('update: to an invalid value', async () => {
    await item(fullItem());
    await assertFails(updateDoc(doc(db, 'items/i1'), { count: 'x' }));
  });
  test('update: removing a required field', async () => {
    await item(fullItem());
    const { deleteField } = await import('firebase/firestore');
    await assertFails(updateDoc(doc(db, 'items/i1'), { name: deleteField() }));
  });
});

// The difference between the two update modes: a stored document that is
// already invalid (written with rules off) and an update that does not
// touch the invalid field.
describe(`update mode: ${updateMode}`, () => {
  test('an update that leaves an invalid field alone', async () => {
    await env.withSecurityRulesDisabled((ctx) =>
      setDoc(doc(ctx.firestore(), 'items/i1'), withValue('count', 'bad')),
    );
    const write = updateDoc(doc(db, 'items/i1'), { name: 'pear' });
    await (updateMode === 'changed' ? assertSucceeds(write) : assertFails(write));
  });
});

// The rules generated from example/firestore.yaml: they compile, and the
// x-firestore-rules condition on posts uses the {userId} wildcard.
describe('example/firestore.yaml', () => {
  let ex;
  before(async () => {
    ex = await initializeTestEnvironment({
      projectId: 'demo-firespec-example',
      firestore: {
        rules: readFileSync(process.env.FIRESPEC_EXAMPLE_RULES, 'utf8'),
      },
    });
  });
  after(async () => ex?.cleanup());

  const post = { title: 'Hello', body: 'First post', publishedAt: Timestamp.now() };
  test('the owner may write a valid post', () =>
    assertSucceeds(
      setDoc(doc(ex.authenticatedContext('u1').firestore(), 'users/u1/posts/p1'), post),
    ));
  test('another user may not', () =>
    assertFails(
      setDoc(doc(ex.authenticatedContext('u2').firestore(), 'users/u1/posts/p2'), post),
    ));
  test('the owner may not write an empty title (minLength)', () =>
    assertFails(
      setDoc(doc(ex.authenticatedContext('u1').firestore(), 'users/u1/posts/p3'), {
        ...post,
        title: '',
      }),
    ));
  test('users stay closed (no x-firestore-rules)', () =>
    assertFails(
      setDoc(doc(ex.authenticatedContext('u1').firestore(), 'users/u1'), {
        displayName: 'A',
      }),
    ));
});
