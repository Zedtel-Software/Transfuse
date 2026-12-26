// Transfuse Server web admin. Plain JS, no build step; talks to /api/v1 with the session cookie.
(() => {
  const $ = (sel) => document.querySelector(sel);
  const api = async (path, opts = {}) => {
    const res = await fetch('/api/v1' + path, {
      credentials: 'same-origin',
      ...opts,
      headers: { ...(opts.body && !(opts.body instanceof Blob) && typeof opts.body === 'string' && opts.json !== false ? { 'Content-Type': 'application/json' } : {}), ...(opts.headers || {}) },
    });
    if (res.status === 401 && !path.startsWith('/login')) { showLogin(); throw new Error('Sign in required'); }
    const text = await res.text();
    const data = text ? JSON.parse(text) : null;
    if (!res.ok) { const err = new Error((data && data.error) || res.statusText); err.data = data; err.status = res.status; throw err; }
    return data;
  };
  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const initials = (name = '?') => name.split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0]).join('').toUpperCase() || '?';
  const fmtTime = (iso) => new Date(iso).toLocaleString([], { weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
  const fmtDur = (sec) => { sec = Math.round(sec || 0); const h = Math.floor(sec / 3600), m = Math.floor((sec % 3600) / 60), s = sec % 60; return h ? `${h}h ${String(m).padStart(2, '0')}m` : m ? `${m}m ${String(s).padStart(2, '0')}s` : `${s}s`; };
  const fmtBytes = (b) => { if (!b) return '0 B'; const u = ['B', 'KB', 'MB', 'GB', 'TB']; const i = Math.min(u.length - 1, Math.floor(Math.log(b) / Math.log(1024))); return (b / 1024 ** i).toFixed(i ? 1 : 0) + ' ' + u[i]; };
  const days = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  let channels = [];
  let exits = [];
  let exitsRendered = false; // the exits tab isn't re-rendered by the timer (checks take a while)
  let recordings = [];
  let logSource = null;
  let tab = 'scheduled';

  // MARK: Sign in

  function showLogin(name) {
    $('#app').hidden = true;
    $('#login').hidden = false;
    if (name) $('#login-name').textContent = name;
    $('#password').focus();
  }

  $('#login-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    $('#login-error').textContent = '';
    try {
      await api('/login', { method: 'POST', body: JSON.stringify({ password: $('#password').value, client: 'Web admin' }) });
      $('#password').value = '';
      start();
    } catch (err) {
      $('#login-error').textContent = err.message;
    }
  });

  $('#logout').addEventListener('click', async () => { await api('/logout', { method: 'POST' }).catch(() => {}); location.reload(); });

  // MARK: Tabs

  document.querySelectorAll('#tabs button').forEach((b) => b.addEventListener('click', () => selectTab(b.dataset.tab)));
  function selectTab(name) {
    tab = name;
    document.querySelectorAll('#tabs button').forEach((b) => b.classList.toggle('on', b.dataset.tab === name));
    document.querySelectorAll('main > section').forEach((s) => { s.hidden = s.id !== 'tab-' + name; });
    if (name === 'logs') startLogs(); else stopLogs();
    if (name === 'exits') exitsRendered = false;
    refresh();
  }

  // MARK: Data

  async function refresh() {
    try {
      const status = await api('/status');
      const local = (status.storage || []).find((s) => s.active) || (status.storage || [])[0];
      $('#status').innerHTML = `${esc(status.name)} · v${esc(status.version)}<br>${status.recordingNow} of ${status.tuners} tuners busy` +
        (local && local.totalBytes ? ` · ${fmtBytes(local.freeBytes)} free on ${esc(local.name)}` : '');
      if (tab === 'scheduled') await renderScheduled();
      if (tab === 'library') await renderLibrary();
      if (tab === 'channels') await renderChannels();
      if (tab === 'exits' && !exitsRendered) await renderExits();
      if (tab === 'storage') await renderStorage();
    } catch (err) {
      if (err.status !== 401) console.error(err);
    }
  }

  function badge(r) {
    switch (r.status) {
      case 'recording': return '<span class="badge live">● REC</span>';
      case 'completed': return '<span class="badge ok">DONE</span>';
      case 'stopped': return '<span class="badge gold">STOPPED</span>';
      case 'failed': return '<span class="badge bad">FAILED</span>';
      case 'cancelled': return '<span class="badge">CANCELLED</span>';
      default: return '<span class="badge">SCHEDULED</span>';
    }
  }

  async function renderScheduled() {
    const [recs, series, conflicts] = await Promise.all([api('/recordings?status=scheduled,recording'), api('/series'), api('/conflicts')]);
    recordings = recs;
    const byId = Object.fromEntries(recs.map((r) => [r.id, r]));
    $('#conflicts').innerHTML = conflicts.conflicts.map((c) => `
      <div class="conflict"><b>Recording conflict</b> — all ${conflicts.tuners} tuners are in use ${fmtTime(c.start)}.
      ${c.recordings.map((id) => esc(byId[id]?.title || id)).join(' · ')}. Cancel one to free a tuner.</div>`).join('');

    const now = recs.filter((r) => r.status === 'recording');
    $('#recording-now').innerHTML = now.length ? now.map((r) => {
      const pct = Math.min(100, (r.capturedSeconds / r.durationSeconds) * 100);
      return `<div class="item"><div class="tile">●</div><div class="grow">
        <div class="title">${esc(r.title)}</div>
        <div class="sub">${esc(r.channelName || 'Stream')} · started ${fmtTime(r.startedAt || r.start)} · ${fmtDur(r.capturedSeconds)} captured of ${fmtDur(r.durationSeconds)} · ${fmtBytes(r.bytes)}</div>
        <div class="progress"><span style="width:${pct}%"></span></div></div>
        <button data-watch="${r.id}">Watch</button><button class="danger" data-stop="${r.id}">Stop</button></div>`;
    }).join('') : '<div class="empty">Nothing recording right now.</div>';

    const upcoming = recs.filter((r) => r.status === 'scheduled');
    $('#upcoming').innerHTML = upcoming.length ? upcoming.map((r) => `
      <div class="item"><div class="tile">${esc(initials(r.channelName || r.title))}</div><div class="grow">
        <div class="title">${esc(r.title)} ${r.seriesId ? '<span class="badge ok">SERIES</span>' : ''}</div>
        <div class="sub">${esc(r.channelName || 'Stream')} · ${fmtTime(r.start)} · ${fmtDur(r.durationSeconds)}</div></div>
        <button data-edit="${r.id}">Edit</button><button class="danger" data-cancel="${r.id}">Cancel</button></div>`).join('')
      : '<div class="empty">No upcoming recordings. Use “Schedule Recording” to add one.</div>';

    const active = series.filter((s) => !s.cancelled);
    seriesList = active;
    $('#series').innerHTML = active.length ? active.map((s) => `
      <div class="item"><div class="tile">↻</div><div class="grow">
        <div class="title">${esc(s.title)} ${s.profile ? `<span class="badge">${esc(s.profile.toUpperCase())}</span>` : ''}</div>
        <div class="sub">${s.weekdays.map((d) => days[d]).join(', ')} at ${esc(s.startLocal)} (${esc(s.timeZone || 'UTC')}) · ${fmtDur(s.durationSeconds)}${s.keepLatest ? ` · keeps the latest ${s.keepLatest}` : ''}</div></div>
        <button data-edit-series="${s.id}">Edit</button>
        <button class="danger" data-cancel-series="${s.id}">Cancel series</button></div>`).join('')
      : '<div class="empty">No series.</div>';
  }

  async function renderLibrary() {
    const recs = await api('/recordings?status=completed,stopped,failed');
    const filter = $('#library-filter').value.toLowerCase();
    const shown = recs.filter((r) => !filter || r.title.toLowerCase().includes(filter)).reverse();
    recordings = recs;
    $('#library').innerHTML = shown.length ? shown.map((r) => `
      <div class="rec"><div class="thumb">${badge(r)}<span class="dur">${fmtDur(r.capturedSeconds)}</span></div>
        <div class="body"><b>${esc(r.title)}</b>
          <span class="muted small">${esc(r.channelName || 'Stream')} · ${fmtTime(r.start)} · ${fmtBytes(r.bytes)}</span>
          ${r.error ? `<span class="error small">${esc(r.error)}</span>` : ''}
          ${r.commercials?.length ? `<span class="muted small">${r.commercials.length} commercial break${r.commercials.length > 1 ? 's' : ''} marked</span>` : r.commercialStatus === 'running' ? '<span class="muted small">Finding commercials…</span>' : ''}
          <div class="actions">
            ${r.status !== 'failed' ? `<button data-watch="${r.id}">Watch</button><button data-download="${r.id}">Download MP4</button>` : ''}
            <button class="danger" data-delete="${r.id}">Delete</button>
          </div></div></div>`).join('') : '<div class="empty">No recordings yet.</div>';
  }

  const flag = (cc) => (cc && /^[A-Z]{2}$/.test(cc)) ? String.fromCodePoint(...[...cc].map((ch) => 0x1f1a5 + ch.charCodeAt(0))) : '🌐';

  async function renderChannels() {
    [channels, exits] = await Promise.all([api('/channels'), api('/exits').catch(() => [])]);
    if (document.activeElement && document.activeElement.matches('#channels select')) return; // don't reset a picker in use
    const route = (c) => exits.length ? `<select data-channel-exit="${c.id}" title="Route via">
        <option value="">Direct</option>${exits.map((x) => `<option value="${x.id}" ${c.exit === x.id ? 'selected' : ''}>${flag(x.country)} ${esc(x.name)}</option>`).join('')}</select>` : '';
    $('#channels').innerHTML = channels.length ? channels.map((c) => `
      <div class="item">${c.logo ? `<img src="${esc(c.logo)}" alt="" class="tile" style="object-fit:contain;background:#fff">` : `<div class="tile">${esc(c.number || initials(c.name))}</div>`}
        <div class="grow"><div class="title">${esc(c.name)}</div><div class="sub">${esc([c.number && 'Ch ' + c.number, c.group, c.tvgId].filter(Boolean).join(' · '))}</div></div>
        ${route(c)}<button data-watch-live="${c.id}">Watch Live</button><button data-record-channel="${c.id}">Record…</button></div>`).join('')
      : '<div class="empty">No channels yet. Import an M3U playlist above.</div>';
  }

  document.body.addEventListener('change', async (e) => {
    const select = e.target.closest('select[data-channel-exit]');
    if (!select) return;
    try {
      await api('/channels/exit', { method: 'PUT', body: JSON.stringify({ channelIds: [select.dataset.channelExit], exit: select.value }) });
      select.blur();
    } catch (err) {
      alert(err.message);
    }
  });

  const kinds = { wireguard: 'WireGuard', http: 'HTTP proxy', socks5: 'SOCKS5' };

  async function renderExits() {
    [exits, channels] = await Promise.all([api('/exits'), channels.length ? channels : api('/channels').catch(() => [])]);
    exitsRendered = true;
    const used = (id) => channels.filter((c) => c.exit === id).length;
    $('#exits').innerHTML = exits.length ? exits.map((x) => `
      <div class="item"><div class="tile">${flag(x.country)}</div>
        <div class="grow"><div class="title">${esc(x.name)}</div>
          <div class="sub">${esc([kinds[x.kind] || x.kind, x.endpoint, used(x.id) ? used(x.id) + ' channels' : ''].filter(Boolean).join(' · '))}</div>
          <div class="sub" id="check-${x.id}"></div></div>
        <button data-check-exit="${x.id}">Check</button><button data-delete-exit="${x.id}" class="ghost">Delete</button></div>`).join('')
      : '<div class="empty">No VPN exits yet. Add a WireGuard config from your VPN provider, or a proxy.</div>';
  }

  async function checkExit(id, button) {
    const out = $(`#check-${id}`);
    button.disabled = true;
    out.textContent = 'Checking…';
    try {
      const loc = await api(`/exits/${id}/check`, { method: 'POST' });
      out.innerHTML = `<span class="badge ok">CONNECTED</span> ${flag(loc.country)} ${esc(loc.country)} · ${esc(loc.ip)} · ${loc.latencyMs} ms`;
    } catch (err) {
      out.innerHTML = `<span class="badge bad">FAILED</span> ${esc(err.message)}`;
    } finally {
      button.disabled = false;
    }
  }

  $('#new-exit').addEventListener('click', () => {
    $('#exit-form').reset();
    $('#x-error').textContent = '';
    showKind();
    $('#exit-dialog').showModal();
  });
  const showKind = () => {
    const wg = $('#x-kind').value === 'wireguard';
    $('#x-wireguard').hidden = !wg;
    $('#x-proxy').hidden = wg;
  };
  $('#x-kind').addEventListener('change', showKind);
  $('#x-file').addEventListener('change', async (e) => {
    const file = e.target.files[0];
    if (!file) return;
    $('#x-config').value = await file.text();
    if (!$('#x-name').value) $('#x-name').value = file.name.replace(/\.conf$/i, '');
  });
  $('#x-submit').addEventListener('click', async (e) => {
    e.preventDefault();
    const kind = $('#x-kind').value;
    const body = { name: $('#x-name').value, country: $('#x-country').value, kind };
    if (kind === 'wireguard') body.wireguard = $('#x-config').value; else body.proxyUrl = $('#x-url').value;
    try {
      await api('/exits', { method: 'POST', body: JSON.stringify(body) });
      $('#exit-dialog').close();
      await renderExits();
    } catch (err) {
      $('#x-error').textContent = err.message;
    }
  });

  async function renderStorage() {
    const targets = await api('/storage');
    $('#storage').innerHTML = targets.map((t) => `
      <div class="item"><div class="tile">${esc(t.name.slice(0, 1))}</div><div class="grow">
        <div class="title">${esc(t.name)} ${t.active ? '<span class="badge ok">ACTIVE</span>' : ''} ${t.online ? '' : '<span class="badge bad">OFFLINE</span>'}</div>
        <div class="sub">${esc(t.kind === 'rclone' ? 'rclone · ' + t.path : t.path)}${t.totalBytes ? ` · ${fmtBytes(t.freeBytes)} free of ${fmtBytes(t.totalBytes)}` : ''}${t.error ? ' · ' + esc(t.error) : ''}</div></div>
        <button data-check-target="${t.id}">Check</button>
        ${t.removable ? `<button class="ghost" data-remove-target="${t.id}">Remove</button>` : ''}
        ${t.active ? '' : `<button data-use-target="${t.id}">Use</button>`}</div>`).join('');
  }

  // Add Storage: a folder on the server, a new rclone remote from the server's backend list,
  // or an existing remote.
  let rclone = { available: false, remotes: [], backends: [] };
  $('#new-storage').addEventListener('click', async () => {
    $('#storage-form').reset();
    $('#st-error').textContent = '';
    try { rclone = await api('/storage/rclone'); } catch { rclone = { available: false, remotes: [], backends: [] }; }
    const options = ['<option value="path">Folder on the server (mounted NAS share)</option>'];
    if (rclone.available) {
      rclone.backends.forEach((b) => options.push(`<option value="b:${esc(b.type)}">${esc(b.name)}</option>`));
      if (rclone.remotes.length) options.push('<option value="remote">Existing rclone remote</option>');
    }
    $('#st-kind').innerHTML = options.join('');
    $('#st-remote').innerHTML = rclone.remotes.map((r) => `<option>${esc(r)}</option>`).join('');
    showStorageKind();
    $('#storage-dialog').showModal();
  });
  const storageBackend = () => {
    const v = $('#st-kind').value;
    return v.startsWith('b:') ? rclone.backends.find((b) => b.type === v.slice(2)) : null;
  };
  const showStorageKind = () => {
    const kind = $('#st-kind').value;
    const backend = storageBackend();
    $('#st-path-row').hidden = kind !== 'path';
    $('#st-remote-row').hidden = kind !== 'remote';
    $('#st-folder-row').hidden = kind === 'path';
    $('#st-folder').placeholder = backend ? backend.folderHint : 'Transfuse';
    $('#st-about').textContent = backend ? backend.description : kind === 'remote'
      ? 'A remote from the server\'s rclone.conf, including ones that sign in through a browser.'
      : rclone.available ? 'Mount the share on the server first; recordings are written straight to it.'
      : 'rclone isn\'t installed, so only folders can be added. The Docker image includes it.';
    $('#st-fields').innerHTML = backend ? backend.fields.map((f) => `<label>${esc(f.label)}${f.options
      ? `<select data-setting="${esc(f.key)}">${f.required ? '' : '<option value="">Default</option>'}${f.options.map((o) => `<option>${esc(o)}</option>`).join('')}</select>`
      : `<input data-setting="${esc(f.key)}" type="${f.secret ? 'password' : 'text'}" placeholder="${esc(f.placeholder || (f.required ? 'Required' : 'Optional'))}"${f.required ? ' required' : ''}>`}</label>`).join('') : '';
  };
  $('#st-kind').addEventListener('change', showStorageKind);
  $('#st-submit').addEventListener('click', async (e) => {
    e.preventDefault();
    const kind = $('#st-kind').value;
    const body = { name: $('#st-name').value || ($('#st-kind').selectedOptions[0]?.textContent || 'Storage').split(' (')[0] };
    if (kind === 'path') Object.assign(body, { kind: 'path', path: $('#st-path').value.trim() });
    else if (kind === 'remote') Object.assign(body, { kind: 'rclone', path: `${$('#st-remote').value}:${$('#st-folder').value.trim() || 'Transfuse'}` });
    else {
      const settings = {};
      document.querySelectorAll('#st-fields [data-setting]').forEach((el) => { if (el.value) settings[el.dataset.setting] = el.value; });
      Object.assign(body, { kind: 'rclone', backend: kind.slice(2), settings, folder: $('#st-folder').value.trim() });
    }
    const button = $('#st-submit');
    button.disabled = true;
    button.textContent = 'Checking…';
    try {
      const added = await api('/storage', { method: 'POST', body: JSON.stringify(body) });
      if ($('#st-use').checked) await api('/storage/active', { method: 'PUT', body: JSON.stringify({ id: added.id }) });
      $('#storage-dialog').close();
      await renderStorage();
    } catch (err) {
      $('#st-error').textContent = err.message;
    } finally {
      button.disabled = false;
      button.textContent = 'Add';
    }
  });

  // MARK: Actions

  document.body.addEventListener('click', async (e) => {
    const b = e.target.closest('button');
    if (!b) return;
    const d = b.dataset;
    try {
      if (d.stop && confirm('Stop this recording now? What was captured is kept.')) await api(`/recordings/${d.stop}/stop`, { method: 'POST' });
      if (d.cancel && confirm('Cancel this recording?')) await api(`/recordings/${d.cancel}/cancel`, { method: 'POST' });
      if (d.cancelSeries && confirm('Cancel the whole series? A recording in progress will finish.')) await api(`/series/${d.cancelSeries}`, { method: 'DELETE' });
      if (d.delete && confirm('Delete this recording and its files?')) await api(`/recordings/${d.delete}`, { method: 'DELETE' });
      if (d.useTarget) await api('/storage/active', { method: 'PUT', body: JSON.stringify({ id: d.useTarget }) });
      if (d.checkTarget) {
        b.textContent = 'Checking…';
        const t = await api(`/storage/${d.checkTarget}/check`, { method: 'POST' });
        alert(t.online ? `${t.name} is working${t.totalBytes ? ` · ${fmtBytes(t.freeBytes)} free` : ''}.` : `${t.name}: ${t.error || 'offline'}`);
        await renderStorage();
      }
      if (d.removeTarget && confirm('Remove this storage? Files already there are kept.')) {
        await api(`/storage/${d.removeTarget}`, { method: 'DELETE' });
        await renderStorage();
      }
      if (d.watch) watch(d.watch);
      if (d.watchLive) await watchLive(d.watchLive, b);
      if (d.download) download(d.download, b);
      if (d.edit) edit(d.edit);
      if (d.editSeries) await editSeries(d.editSeries);
      if (d.recordChannel) openSchedule(d.recordChannel);
      if (d.checkExit) await checkExit(d.checkExit, b);
      if (d.deleteExit && confirm('Delete this VPN exit? Channels using it will play directly.')) {
        await api(`/exits/${d.deleteExit}`, { method: 'DELETE' });
        await renderExits();
      }
      if (d.stop || d.cancel || d.cancelSeries || d.delete || d.useTarget) refresh();
    } catch (err) {
      alert(err.message);
    }
  });

  $('#library-filter').addEventListener('input', () => renderLibrary());

  async function download(id, button) {
    button.disabled = true;
    button.textContent = 'Preparing…';
    try {
      let x = await api(`/recordings/${id}/exports`, { method: 'POST', body: JSON.stringify({ format: 'mp4' }) });
      while (x.status === 'running' || x.status === 'queued') {
        await new Promise((r) => setTimeout(r, 1500));
        x = await api(`/exports/${x.id}`);
      }
      if (x.status !== 'ready') throw new Error(x.error || 'Export failed');
      location.href = x.downloadUrl;
    } finally {
      button.disabled = false;
      button.textContent = 'Download MP4';
    }
  }

  let seriesList = [];
  async function editSeries(id) {
    const s = seriesList.find((x) => x.id === id);
    if (!s) return;
    const startLocal = prompt('Start time (HH:MM, ' + (s.timeZone || 'UTC') + ')', s.startLocal);
    if (startLocal === null) return;
    const minutes = prompt('Duration (minutes)', Math.round(s.durationSeconds / 60));
    if (minutes === null) return;
    const keep = prompt('Keep only the latest … episodes (0 = all)', s.keepLatest || 0);
    if (keep === null) return;
    await api(`/series/${id}`, { method: 'PATCH', body: JSON.stringify({
      startLocal: startLocal.trim(), durationSeconds: Math.max(1, parseInt(minutes, 10) || 1) * 60, keepLatest: Math.max(0, parseInt(keep, 10) || 0),
    }) });
    refresh();
  }

  async function edit(id) {
    const r = recordings.find((x) => x.id === id);
    if (!r) return;
    const title = prompt('Name', r.title);
    if (title === null) return;
    const minutes = prompt('Duration (minutes)', Math.round(r.durationSeconds / 60));
    if (minutes === null) return;
    await api(`/recordings/${id}`, { method: 'PATCH', body: JSON.stringify({ title, durationSeconds: Math.max(1, parseInt(minutes, 10) || 1) * 60 }) });
    refresh();
  }

  // MARK: Schedule dialog

  $('#s-days').innerHTML = days.map((d, i) => `<label><input type="checkbox" value="${i}"> ${d}</label>`).join('');
  $('#new-recording').addEventListener('click', () => openSchedule());

  async function openSchedule(channelId) {
    if (!channels.length) channels = await api('/channels').catch(() => []);
    $('#s-channel').innerHTML = '<option value="">— Stream URL —</option>' + channels.map((c) => `<option value="${c.id}">${esc((c.number ? c.number + ' · ' : '') + c.name)}</option>`).join('');
    $('#s-channel').value = channelId || (channels[0] ? channels[0].id : '');
    const start = new Date(Date.now() + 60_000);
    start.setSeconds(0, 0);
    $('#s-start').value = new Date(start - start.getTimezoneOffset() * 60_000).toISOString().slice(0, 16);
    $('#s-error').textContent = '';
    $('#schedule-dialog').showModal();
  }

  $('#s-submit').addEventListener('click', async (e) => {
    e.preventDefault();
    const start = new Date($('#s-start').value);
    const minutes = parseInt($('#s-minutes').value, 10);
    const weekdays = [...document.querySelectorAll('#s-days input:checked')].map((c) => parseInt(c.value, 10));
    const base = { title: $('#s-title').value, channelId: $('#s-channel').value || undefined, streamUrl: $('#s-url').value || undefined, durationSeconds: minutes * 60 };
    try {
      if (weekdays.length) {
        await api('/series', { method: 'POST', body: JSON.stringify({ ...base, weekdays, startLocal: $('#s-start').value.slice(11, 16), timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone }) });
      } else {
        try {
          await api('/recordings', { method: 'POST', body: JSON.stringify({ ...base, start: start.toISOString() }) });
        } catch (err) {
          if (err.status === 409 && confirm(`${err.message}. Schedule anyway? It will wait for a free tuner.`)) {
            await api('/recordings', { method: 'POST', body: JSON.stringify({ ...base, start: start.toISOString(), force: true }) });
          } else if (err.status === 409) {
            return;
          } else throw err;
        }
      }
      $('#schedule-dialog').close();
      selectTab('scheduled');
    } catch (err) {
      $('#s-error').textContent = err.message;
    }
  });

  // MARK: Imports

  async function importFrom(kind, url, file) {
    const path = kind === 'm3u' ? '/channels/import' : '/guide/import';
    const result = url
      ? await api(path, { method: 'POST', body: JSON.stringify({ url }) })
      : await api(path, { method: 'POST', body: await file.text(), json: false, headers: { 'Content-Type': 'text/plain' } });
    alert(kind === 'm3u' ? `Imported ${result.imported} channels.` : `Imported ${result.programmes} programmes (${result.matchedToChannels} matched to channels).`);
    refresh();
  }
  $('#m3u-form').addEventListener('submit', (e) => { e.preventDefault(); importFrom('m3u', $('#m3u-url').value).catch((err) => alert(err.message)); });
  $('#xmltv-form').addEventListener('submit', (e) => { e.preventDefault(); importFrom('xmltv', $('#xmltv-url').value).catch((err) => alert(err.message)); });
  $('#m3u-file').addEventListener('change', (e) => e.target.files[0] && importFrom('m3u', '', e.target.files[0]).catch((err) => alert(err.message)));
  $('#xmltv-file').addEventListener('change', (e) => e.target.files[0] && importFrom('xmltv', '', e.target.files[0]).catch((err) => alert(err.message)));

  // MARK: Watch (with commercial skip)

  let hls = null;
  let live = null; // { id, viewer, timer } while watching live TV

  function play(src) {
    const video = $('#video');
    if (hls) { hls.destroy(); hls = null; }
    if (video.canPlayType('application/vnd.apple.mpegurl')) {
      video.src = src;
      $('#w-note').textContent = '';
    } else if (window.Hls && Hls.isSupported()) {
      hls = new Hls();
      hls.loadSource(src);
      hls.attachMedia(video);
      $('#w-note').textContent = 'Plays H.264/AAC in this browser. Safari plays every format natively.';
    } else {
      $('#w-note').textContent = 'This browser cannot play HLS. Try Safari or the Transfuse app.';
    }
    $('#watch-dialog').showModal();
    video.play().catch(() => {});
  }

  async function watch(id) {
    const r = await api(`/recordings/${id}`);
    const video = $('#video');
    $('#w-title').textContent = r.title;
    $('#w-sub').textContent = `${r.channelName || 'Stream'} · ${fmtTime(r.start)}${r.status === 'recording' ? ' · still recording' : ''}`;
    const ads = r.commercials || [];
    const total = r.capturedSeconds || r.durationSeconds;
    $('#markers').innerHTML = ads.map((c) => `<span style="left:${(c.start / total) * 100}%;width:${((c.end - c.start) / total) * 100}%"></span>`).join('');
    const skip = $('#skip');
    video.ontimeupdate = () => {
      const t = video.currentTime;
      const ad = ads.find((c) => t >= c.start && t < c.end - 0.5);
      skip.hidden = !ad;
      skip.onclick = () => { if (ad) video.currentTime = ad.end; };
    };
    play(r.playlistUrl);
  }

  // Live TV: join the channel's session, keep it alive while the dialog is open, leave on close.
  async function watchLive(channelId, button) {
    const label = button.textContent;
    button.disabled = true;
    button.textContent = 'Tuning…';
    try {
      const s = await api('/live', { method: 'POST', body: JSON.stringify({ channelId }) });
      $('#w-title').textContent = s.channelName;
      $('#w-sub').textContent = s.recordingId ? 'Live · watching the recording in progress' : 'Live · pause or rewind to when you tuned in';
      $('#markers').innerHTML = '';
      $('#skip').hidden = true;
      $('#video').ontimeupdate = null;
      const timer = setInterval(() => api(`/live/${s.id}?viewer=${s.viewer}`).catch((err) => {
        if (err.status === 410) { $('#w-note').textContent = err.message; clearInterval(timer); }
      }), 30000);
      live = { id: s.id, viewer: s.viewer, timer };
      play(s.playlistUrl);
    } catch (err) {
      alert(err.status === 409 ? `All tuners are busy. ${err.message}` : err.message);
    } finally {
      button.disabled = false;
      button.textContent = label;
    }
  }

  function closeWatch() {
    $('#video').pause();
    if (hls) { hls.destroy(); hls = null; }
    if (live) {
      clearInterval(live.timer);
      api(`/live/${live.id}?viewer=${live.viewer}`, { method: 'DELETE' }).catch(() => {});
      live = null;
    }
    $('#watch-dialog').close();
  }
  $('#w-close').addEventListener('click', closeWatch);
  $('#watch-dialog').addEventListener('cancel', (e) => { e.preventDefault(); closeWatch(); });

  // MARK: Logs

  function appendLog(e) {
    const level = $('#log-level').value;
    const order = { DEBUG: 0, INFO: 1, WARN: 2, ERROR: 3 };
    if (order[e.level] < order[level.toUpperCase()]) return;
    const q = $('#log-filter').value.toLowerCase();
    if (q && !e.message.toLowerCase().includes(q)) return;
    const pre = $('#logs');
    const atBottom = pre.scrollTop + pre.clientHeight >= pre.scrollHeight - 30;
    const line = document.createElement('div');
    line.className = e.level;
    line.textContent = `${new Date(e.time).toLocaleTimeString()}  ${e.level.padEnd(5)}  ${e.message}`;
    pre.appendChild(line);
    if (atBottom) pre.scrollTop = pre.scrollHeight;
  }
  async function startLogs() {
    stopLogs();
    $('#logs').textContent = '';
    const entries = await api(`/logs?level=${$('#log-level').value}&q=${encodeURIComponent($('#log-filter').value)}&limit=1000`);
    entries.forEach(appendLog);
    logSource = new EventSource('/api/v1/logs/stream');
    logSource.addEventListener('log', (ev) => appendLog(JSON.parse(ev.data)));
  }
  function stopLogs() { if (logSource) { logSource.close(); logSource = null; } }
  $('#log-level').addEventListener('change', startLogs);
  $('#log-filter').addEventListener('change', startLogs);

  // MARK: Start

  async function start() {
    const status = await api('/status');
    if (status.passwordRequired && !status.signedIn) { showLogin(status.name); return; }
    $('#login').hidden = true;
    $('#app').hidden = false;
    selectTab(tab);
    const events = new EventSource('/api/v1/events');
    events.addEventListener('recording', () => refresh());
    setInterval(refresh, 5000);
  }
  start();
})();
