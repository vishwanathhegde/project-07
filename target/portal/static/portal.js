const $ = selector => document.querySelector(selector);
let tickets = [], selected;
const el = (tag, text) => {
  const node = document.createElement(tag);
  node.textContent = text;
  return node;
};

async function api(url, data) {
  const res = await fetch('/api/' + url, data ? {
    method: 'POST', headers: {'Content-Type':'application/json'}, body: JSON.stringify(data)
  } : {});
  if (res.status === 401 && url !== 'login') {
    $('#login').hidden = false;
    $('#logout').hidden = $('#home').hidden = true;
    $('#modal').close();
    return null;
  }
  if (!res.ok) throw Error(res.status === 401 ? 'Check your username and password.' :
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
  $('#meta').textContent = '#' + t.id + ' · ' + t.status + ' · ' + t.submitted_at.slice(0, 10);
  $('#subject').textContent = t.subject;
  $('#body').textContent = t.body;
  $('#replies').replaceChildren();
  for (const r of t.replies) {
    const row = el('article','');
    row.append(el('strong', r.author + ' · Support'), el('p', r.body));
    $('#replies').append(row);
  }
  if (!t.replies.length) $('#replies').append(el('p', 'No support replies yet.'));
  $('#messages')?.replaceChildren();
  $('#ask')?.reset();
  $('#detail').hidden = false;
}

async function refresh(id) {
  const data = await api('tickets');
  if (!data) return;
  tickets = data.tickets;
  $('#search').value = '';
  $('#greeting').textContent = 'Welcome, ' + data.name;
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
    button.disabled = true;
    try {
      await submit(Object.fromEntries(new FormData(node)));
      node.reset();
    } catch (e) {
      error.textContent = e.message;
    } finally {
      button.disabled = false;
    }
  };
}

document.querySelectorAll('[data-name]').forEach(button => {
  button.onclick = () => {
    const name = button.dataset.name;
    $('#signin [name=name]').value = name;
    $('#signin [name=password]').value = name + '-demo';
    $('#signin .primary').focus();
  };
});
$('#logout').onclick = async () => { await api('logout', {}); location.reload(); };
$('#new').onclick = () => $('#modal').showModal();
$('#cancel').onclick = () => $('#modal').close();
$('#search').oninput = list;
form('#signin', async data => { await api('login', data); await refresh(); });
form('#create', async data => {
  const result = await api('tickets', data);
  $('#modal').close();
  if (result) await refresh(result.id);
});
form('#ask', async data => {
  const ticket = selected;
  const log = $('#messages');
  const q = el('p', data.question);
  q.className = 'question';
  const reply = el('p', 'Checking this ticket…');
  log.append(q, reply);
  const result = await api('tickets/' + ticket + '/chat', data);
  if (result && selected === ticket) {
    reply.textContent = result.mode + '\n' + result.text;
    log.scrollTop = log.scrollHeight;
  }
});
window.addEventListener('unhandledrejection', event => { $('#error').textContent = event.reason.message; });
refresh();
