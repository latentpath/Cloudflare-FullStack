import { newSession } from "./session-helper";
import { env } from 'cloudflare:workers';
import { SELF } from 'cloudflare:test';
import { beforeEach, expect, it } from 'vitest';

let user: string;
let access: string;
const get = (query = '') => SELF.fetch(`https://example.com/api/v1/todos${query}`, { headers: { authorization: `Bearer ${access}` } });
beforeEach(async () => {
  await env.DB.prepare('DELETE FROM todos').run();
  await env.DB.prepare('DELETE FROM sessions').run();
  await env.DB.prepare('DELETE FROM users').run();
  const session = await newSession(); user = session.user; access = session.access;
});
it('paginates ties without omissions and validates cursor conditions', async () => {
  for (let i = 0; i < 5; i++) {
    const id = `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`;
    await env.DB.prepare("INSERT INTO todos VALUES (?, ?, ?, '', 0, ?, ?)").bind(id, user, '100% task', '2026-12-01T00:00:00.000Z', '2026-12-01T00:00:00.000Z').run();
  }
  const ids: string[] = [];
  let cursor: string | null = null;
  do {
    const params = new URLSearchParams({q: '%', limit: '2'});
    if (cursor) params.set('cursor', cursor);
    const response = await get(`?${params}`);
    const body = await response.json() as {data: {id: string}[], next_cursor: string | null};
    ids.push(...body.data.map(row => row.id));
    cursor = body.next_cursor;
    if (cursor) expect((await get(`?q=other&cursor=${encodeURIComponent(cursor)}`)).status).toBe(400);
  } while (cursor);
  expect(ids).toEqual([4,3,2,1,0].map(i => `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`));
});
it.each(['?limit=0', '?limit=1&limit=2', '?completed=1', '?unknown=x', '?cursor=broken'])('rejects invalid query %s', async query => {
  expect((await get(query)).status).toBe(400);
});

it('traverses thousands of tied rows without duplicates or omissions', async () => {
  const statements = Array.from({length: 2200}, (_, i) => {
    const id = `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`;
    return env.DB.prepare("INSERT INTO todos VALUES (?, ?, ?, '', ?, ?, ?)").bind(id, user, `task ${i}`, i % 2, '2026-12-01T00:00:00.000Z', '2026-12-01T00:00:00.000Z');
  });
  for (let i = 0; i < statements.length; i += 100) await env.DB.batch(statements.slice(i, i + 100));
  const ids: string[] = [];
  let cursor: string | null = null;
  do {
    const query = new URLSearchParams({limit: '100', completed: 'true'});
    if (cursor) query.set('cursor', cursor);
    const response = await get(`?${query}`);
    expect(response.status).toBe(200);
    const page = await response.json() as {data: {id: string}[], next_cursor: string | null};
    ids.push(...page.data.map(row => row.id));
    cursor = page.next_cursor;
  } while (cursor);
  expect(ids).toEqual(Array.from({length: 1100}, (_, i) => `00000000-0000-4000-8000-${String(2199 - i * 2).padStart(12, '0')}`));
});

it('matches literal LIKE metacharacters in titles, not descriptions', async () => {
  const titles = ['a%b', 'a_b', 'a\\b', 'axb', '🧭'];
  for (const [i, title] of titles.entries()) {
    await env.DB.prepare("INSERT INTO todos VALUES (?, ?, ?, 'a%b', 0, ?, ?)")
      .bind(`00000000-0000-4000-8000-${String(i).padStart(12, '0')}`, user, title, '2026-12-01T00:00:00.000Z', '2026-12-01T00:00:00.000Z').run();
  }
  for (const title of [titles[0], titles[1], titles[2], titles[4]]) {
    const response = await get(`?${new URLSearchParams({q: ` ${title} `})}`);
    const body = await response.json() as {data: {title: string}[]};
    expect(body.data.map(row => row.title)).toEqual([title]);
  }
  expect((await get(`?${new URLSearchParams({q: '🧭'.repeat(201)})}`)).status).toBe(400);
  expect((await get(`?${new URLSearchParams({q: '🧭'.repeat(200)})}`)).status).toBe(200);
});

it('matches NUL within both search and stored title literally', async () => {
  for (const [i, title] of ['foo', 'foo\0bar', 'prefix\0needle'].entries()) {
    await insertNulTitle(i, title);
  }
  for (const [query, expected] of [['foo\0bar', 'foo\0bar'], ['needle', 'prefix\0needle']]) {
    const response = await get(`?${new URLSearchParams({q: query})}`);
    const body = await response.json() as {data: {title: string}[]};
    expect(body.data.map(row => row.title)).toEqual([expected]);
  }
});

async function insertNulTitle(i: number, title: string) {
  const id = `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`;
  await env.DB.prepare("INSERT INTO todos VALUES (?, ?, ?, '', 0, ?, ?)").bind(id, user, title, '2026-12-01T00:00:00.000Z', '2026-12-01T00:00:00.000Z').run();
}
