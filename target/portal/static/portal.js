const $ = selector => document.querySelector(selector);
let tickets = [], selected;
const el = (tag, text) => {
  const node = document.createElement(tag);
  node.textContent = text;
  return node;
};

async function api(url, data) {
  const res = await fetch('/support/api/' + url, data ? {
    method: 'POST', headers: {'Content-Type':'application/json', 'X-CSRF-Token': $('meta[name=csrf]').content}, body: JSON.stringify(data)
  } : {});
  if (res.status === 403 || (res.status === 401 && url !== 'login')) {
    location.replace('/support');
    return null;
  }
  if (res.status === 404) throw Error('The requested ticket could not be found.');
  if (res.status === 503) throw Error('Support is temporarily unavailable. Please try again later.');
  if (!res.ok) throw Error(res.status === 401 ? 'Invalid username or password.' :
    'Could not complete the request. Check the fields and try again.');
  return res.json();
}

function list() {
  const search = $('#search').value.toLowerCase();
  const rows = $('#rows');
  rows.replaceChildren();
  for (const t of tickets) {
    if (!('#' + t.id + ' ' + t.subject + ' ' + t.status).toLowerCase().includes(search)) continue;
    const button = el('button', '');
    button.append(el('small', '#' + t.id + '  ·  ' + t.status + '  ·  ' + t.category), el('div', t.subject));
    button.setAttribute('aria-current', t.id === selected);
    button.onclick = () => show(t.id);
    rows.append(button);
  }
  if (!rows.childElementCount) rows.append(el('p', 'No tickets match your search.'));
}

async function show(id) {
  selected = id;
  list();
  $('#detail').hidden = true;
  if (!id) return;
  const t = await api('tickets/' + id);
  if (!t || selected !== id) return;
  $('#meta').textContent = '#' + t.id + ' · ' + t.status + ' · ' + t.priority + ' priority · ' + t.category + ' · ' + t.submitted_at.slice(0, 10);
  $('#subject').textContent = t.subject;
  $('#body').textContent = t.body;
  $('#replies').replaceChildren();
  for (const r of t.replies) {
    const row = el('article','');
    row.append(el('strong', r.author + ' · Support'), el('p', r.body));
    $('#replies').append(row);
  }
  if (!t.replies.length) $('#replies').append(el('p', 'No support replies yet.'));
  $('#detail').hidden = false;
}

async function refresh(id) {
  const data = await api('tickets');
  if (!data) return;
  tickets = data.tickets;
  $('#search').value = '';
  $('#greeting').textContent = 'Welcome, ' + data.name;
  $('#profile').textContent = data.company + ' · ' + data.plan + ' subscription';
  $('#login').hidden = true;
  $('#home').hidden = $('#logout').hidden = false;
  await show(id ?? tickets[0]?.id);
}

function form(selector, submit) {
  const node = $(selector);
  if (!node) return;
  node.onsubmit = async event => {
    event.preventDefault();
    const button = node.querySelector('.primary');
    const error = node.querySelector('.error') || $('#error');
    error.textContent = '';
    if (button.disabled) return;
    button.disabled = true;
    const label = button.textContent;
    if (selector === '#create') button.textContent = 'Submitting…';
    try {
      await submit(Object.fromEntries(new FormData(node)));
      node.reset();
    } catch (e) {
      error.textContent = e.message;
    } finally {
      button.disabled = false;
      if (selector === '#create') button.textContent = label;
    }
  };
}

$('#logout').onclick = async () => { await api('logout', {}); location.reload(); };
$('#new').onclick = () => $('#modal').showModal();
$('#cancel').onclick = () => $('#modal').close();
$('#search').oninput = list;
form('#signin', async data => { await api('login', data); location.replace('/support/dashboard'); });
let submission;
form('#create', async data => {
  if (!data.subject.trim() || !data.body.trim()) throw Error('Enter a subject and description.');
  const fields = JSON.stringify(data);
  if (submission?.fields !== fields) {
    // getRandomValues is available on the isolated HTTP origin.
    const bytes = crypto.getRandomValues(new Uint8Array(16));
    submission = {fields, key: Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('')};
  }
  const result = await api('tickets', {...data, request_id: submission.key});
  if (!result) return;
  submission = null;
  $('#modal').close();
  $('#confirmation').textContent = 'Ticket #' + result.id + ' submitted successfully.';
  try { await refresh(result.id); }
  catch { $('#error').textContent = 'Ticket saved. Reload to update your list.'; }
});
window.addEventListener('unhandledrejection', event => { $('#error').textContent = event.reason.message; });
window.addEventListener('pageshow', event => { if (event.persisted) location.reload(); });
if (document.body.dataset.auth === '1') refresh();
