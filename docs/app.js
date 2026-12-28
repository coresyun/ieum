(() => {
  const calm = matchMedia('(prefers-reduced-motion: reduce)').matches;

  // 두 화면 시연은 화면에 보일 때만 움직인다
  const live = new IntersectionObserver((es) => es.forEach((e) => {
    e.target.classList.toggle('is-live', e.isIntersecting);
    e.target.dispatchEvent(new CustomEvent('live', { detail: e.isIntersecting }));
  }), { threshold: 0.3 });
  document.querySelectorAll('.desk').forEach((d) => live.observe(d));
  const restart = (desk) => { if (desk.classList.contains('is-live')) { desk.classList.remove('is-live'); void desk.offsetWidth; desk.classList.add('is-live'); } };

  // 고르기 단추: 누르면 옆 그림의 상태를 바꾸고, 흰 판이 미끄러져 옮겨 간다
  document.querySelectorAll('[data-pick]').forEach((group) => {
    const target = document.getElementById(group.dataset.pick), attr = group.dataset.attr;
    const key = group.matches('[role="tablist"]') ? 'aria-selected' : 'aria-pressed';
    const btns = [...group.querySelectorAll('button')];
    if (group.classList.contains('seg')) {
      const thumb = document.createElement('i');
      thumb.className = 'seg__thumb'; thumb.setAttribute('aria-hidden', 'true');
      group.prepend(thumb); group.classList.add('has-thumb'); group.style.setProperty('--n', btns.length);
    }
    const mark = (b) => { btns.forEach((x) => x.setAttribute(key, String(x === b))); group.style.setProperty('--i', btns.indexOf(b)); };
    mark(btns.find((b) => b.getAttribute(key) === 'true') || btns[0]);
    group.addEventListener('click', (ev) => {
      const b = ev.target.closest('button'); if (!b || !target) return;
      mark(b); target.setAttribute(attr, b.value);
      if (target.classList.contains('desk')) restart(target);
    });
    group.addEventListener('keydown', (ev) => {
      const step = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[ev.key], i = btns.indexOf(document.activeElement);
      if (!step || i < 0) return;
      ev.preventDefault();
      const next = btns[(i + step + btns.length) % btns.length]; next.focus(); next.click();
    });

    // 첫 화면 시연은 손대기 전까지 한 바퀴씩 돌고 다음 기능으로 넘어간다. 고르기 단추 아래 줄이 남은 시간을 보여 준다
    if (group.hasAttribute('data-auto') && target && !calm) {
      const span = { move: 8000, copy: 7000, file: 7000 };
      let timer = 0, mine = false;
      const stop = () => { clearTimeout(timer); group.classList.remove('is-auto'); };
      const run = () => {
        stop(); if (mine || !target.classList.contains('is-live')) return;
        const now = btns.find((b) => b.getAttribute(key) === 'true'), ms = span[now.value] || 8000;
        group.style.setProperty('--auto', ms + 'ms'); void group.offsetWidth; group.classList.add('is-auto');
        timer = setTimeout(() => { btns[(btns.indexOf(now) + 1) % btns.length].click(); run(); }, ms);
      };
      ['pointerdown', 'keydown'].forEach((ev) => group.addEventListener(ev, () => { mine = true; stop(); }));
      target.addEventListener('live', (e) => { if (e.detail) { restart(target); run(); } else stop(); });
      addEventListener('visibilitychange', () => { if (document.hidden) stop(); else { restart(target); run(); } });
    }
  });

  // 키: 화면의 키를 누르거나 실제 키보드의 Control·Option·Command를 누르면 키가 내려가고, 아래 윈도우 키에 불이 들어오고, 아래 글이 바뀐다
  document.querySelectorAll('[data-keys]').forEach((box) => {
    const rows = [...box.querySelectorAll('li')], byKey = {};
    let touched = false, auto = 0, seen = false, turn = 0;
    const say = box.querySelector('[data-keys-say]');
    const set = (li, on) => { const was = li.classList.contains('is-down'); li.classList.toggle('is-down', on); if (on && !was && say) say.textContent = li.dataset.say; };
    const clear = () => rows.forEach((li) => set(li, false));
    const mine = () => { if (!touched) { touched = true; clearInterval(auto); clear(); } };
    rows.forEach((li) => {
      const b = li.querySelector('button'); byKey[b.dataset.key] = li;
      b.addEventListener('pointerdown', () => { mine(); set(li, true); });
      ['pointerup', 'pointerleave', 'pointercancel', 'blur'].forEach((ev) => b.addEventListener(ev, () => set(li, false)));
      b.addEventListener('keydown', (e) => { if (e.key === ' ' || e.key === 'Enter') { mine(); set(li, true); } });
      b.addEventListener('keyup', (e) => { if (e.key === ' ' || e.key === 'Enter') set(li, false); });
    });
    // 실제 키보드: 누르고 있는 동안 내려가 있고, 둘을 같이 누르면 둘 다 내려간다.
    // 떼는 신호를 놓쳐도(다른 창으로 넘어갔다 올 때) 다음 신호에 담긴 눌림 상태로 다시 맞춘다
    const held = (e) => ({ Control: e.ctrlKey, Alt: e.altKey, Meta: e.metaKey });
    const real = (e) => {
      if (!byKey[e.key] || (e.type === 'keydown' && !seen)) return;
      if (e.key === 'Alt' && seen) e.preventDefault();   // 윈도우 브라우저는 Alt를 떼면 메뉴로 넘어가 다음 키를 못 받는다
      if (e.type === 'keydown') mine(); else if (!touched) return;
      const now = held(e);
      Object.keys(byKey).forEach((k) => set(byKey[k], now[k]));
    };
    addEventListener('keydown', real); addEventListener('keyup', real);
    addEventListener('blur', clear);
    new IntersectionObserver((es) => es.forEach((e) => {
      seen = e.isIntersecting; clearInterval(auto);
      if (!seen || touched || calm) return;
      auto = setInterval(() => { const li = rows[turn++ % rows.length]; set(li, true); setTimeout(() => { if (!touched) set(li, false); }, 520); }, 1500);
    }), { threshold: 0.5 }).observe(box);
  });

  // 모니터 배치: 윈도우 모니터를 잡은 자리 그대로 끌고, 놓으면 맥에서 가장 가까운 쪽에 붙는다
  document.querySelectorAll('.room').forEach((room) => {
    const win = room.querySelector('.room__win');
    const group = document.querySelector('[data-pick="' + room.id + '"]');
    const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
    const say = room.parentElement.querySelector('[data-room-say]'), word = { left: '왼쪽', right: '오른쪽', up: '위쪽', down: '아래쪽' };
    const home = { left: [4, 19.75], right: [60, 19.75], up: [32, 1.875], down: [32, 37.625] };   // 가운데로 맞춰 붙었을 때의 자리(cqw). style.css의 --p-* 값과 같다
    const offset = (ox, oy) => { win.style.setProperty('--ox', ox + 'cqw'); win.style.setProperty('--oy', oy + 'cqw'); };
    if (say) new MutationObserver(() => { say.textContent = word[room.dataset.pos] || ''; }).observe(room, { attributes: true, attributeFilter: ['data-pos'] });
    if (group) group.addEventListener('click', () => offset(0, 0));
    let grab = null;
    const near = (x, y) => {
      // 맥은 윈도우가 붙을 쪽에 맞춰 자리를 비켜 주므로, 맥이 아니라 무대 가운데를 기준으로 어느 쪽인지 정한다
      const r = room.getBoundingClientRect();
      const dx = x + win.offsetWidth / 2 - r.width / 2, dy = y + win.offsetHeight / 2 - r.height / 2;
      return Math.abs(dx) / r.width > Math.abs(dy) / r.height ? (dx > 0 ? 'right' : 'left') : (dy > 0 ? 'down' : 'up');
    };
    win.addEventListener('pointerdown', (e) => {
      const r = room.getBoundingClientRect(), w = win.getBoundingClientRect();
      grab = { dx: e.clientX - w.left, dy: e.clientY - w.top, x: w.left - r.left, y: w.top - r.top };
      try { win.setPointerCapture(e.pointerId); } catch (err) { /* 잡을 수 없는 포인터여도 끌기는 그대로 이어 간다 */ }
      e.preventDefault();
      room.dataset.near = room.dataset.pos; room.classList.add('is-dragging');
      win.style.transform = 'translate(' + grab.x + 'px, ' + grab.y + 'px)';
    });
    win.addEventListener('pointermove', (e) => {
      if (!grab) return;
      const r = room.getBoundingClientRect();
      grab.x = clamp(e.clientX - r.left - grab.dx, 0, r.width - win.offsetWidth);
      grab.y = clamp(e.clientY - r.top - grab.dy, 0, r.height - win.offsetHeight);
      win.style.transform = 'translate(' + grab.x + 'px, ' + grab.y + 'px)';
      room.dataset.near = near(grab.x, grab.y);
    });
    const drop = () => {
      if (!grab) return;
      const to = near(grab.x, grab.y), b = group && group.querySelector('button[value="' + to + '"]');
      const u = room.getBoundingClientRect().width / 100, side = to === 'left' || to === 'right';
      const ox = side ? 0 : clamp(grab.x / u - home[to][0], -24, 24), oy = side ? clamp(grab.y / u - home[to][1], -14, 14) : 0;
      grab = null; room.classList.remove('is-dragging'); win.style.transform = '';
      if (b) b.click(); else room.dataset.pos = to;
      offset(ox, oy);
    };
    win.addEventListener('pointerup', drop); win.addEventListener('pointercancel', drop);
  });

  // 확인 숫자: 열 때마다 무작위, 보이는 동안 4초마다 굴러 올라오며 바뀐다. 같은 묶음(data-digits 값)은 같은 숫자를 보여 준다
  const packs = new Map();
  document.querySelectorAll('[data-digits]').forEach((el) => {
    el.textContent = '';
    for (let k = 0; k < 6; k++) {
      const box = document.createElement('span'); box.className = 'dg'; box.style.setProperty('--k', k);
      box.appendChild(document.createElement('span')); el.appendChild(box);
    }
    const key = el.dataset.digits || el;
    packs.set(key, (packs.get(key) || []).concat(el));
  });
  packs.forEach((els) => {
    const roll = () => {
      const n = String(Math.floor(Math.random() * 1e6)).padStart(6, '0');
      els.forEach((el) => {
        el.querySelectorAll('.dg > span').forEach((s, k) => { s.textContent = n[k]; });
        el.classList.remove('is-roll'); void el.offsetWidth; el.classList.add('is-roll');
      });
    };
    roll();
    els[0].addEventListener('reroll', roll);
    if (calm) return;
    let timer;
    new IntersectionObserver((es) => es.forEach((e) => {
      clearInterval(timer);
      if (e.isIntersecting) timer = setInterval(() => { if (!els[0].closest('.is-held')) roll(); }, 4000);   // 숫자 창 단추를 누른 뒤에는 그 숫자로 멈춘다
    })).observe(els[0]);
  });

  // 버튼: 누른 순간 들어가고, 아주 짧게 눌러도 0.16초는 눌린 채로 있다가 올라온다(받기 버튼은 누르자마자 내려받기로 넘어가서 그냥 두면 눌린 모습이 안 보인다)
  document.querySelectorAll('.btn').forEach((b) => {
    let at = 0, timer;
    const down = () => { clearTimeout(timer); at = performance.now(); b.classList.add('is-pressed'); };
    const up = () => { clearTimeout(timer); timer = setTimeout(() => b.classList.remove('is-pressed'), Math.max(0, 160 - (performance.now() - at))); };
    b.addEventListener('pointerdown', down);
    ['pointerup', 'pointercancel', 'pointerleave'].forEach((ev) => b.addEventListener(ev, up));
    b.addEventListener('keydown', (e) => { if (e.key === 'Enter' && !e.repeat) { down(); up(); } });
  });

  // 숫자 확인 창: 단추를 누르면 실제 앱처럼 다음 화면으로 넘어간다. 양쪽 다 같다고 해야 이어지고, 한쪽이라도 다르다고 하면 끊긴다
  document.querySelectorAll('[data-pair]').forEach((box) => {
    const card = {}; box.querySelectorAll('[data-ask]').forEach((el) => { card[el.dataset.ask] = el; });
    if (!card.mac || !card.win) return;
    const first = (el) => [el.querySelector('.ask__head b').textContent, el.querySelector('.ask__head p').textContent];
    const side = { left: '왼쪽', right: '오른쪽', up: '위쪽', down: '아래쪽' }, room = document.getElementById('room');
    // 윈도우 쪽 글은 앱의 실제 문구(windows/Ieum.Core/Ui/PanelView.cs). 맥은 단추를 누르면 창이 닫힐 뿐이라, '윈도우 연결됨'(메뉴 글)만 앱 문구고 나머지는 설명이다.
    // 맥 창은 처음에 설명 줄이 없으니, 높이가 출렁이지 않게 뒤 화면도 제목 한 줄만 쓴다
    const says = {
      mac: { ask: first(card.mac), wait: ['윈도우에서도 눌러 주세요', ''], done: ['윈도우 연결됨', ''], off: ['연결하지 않았어요', ''] },
      win: { ask: first(card.win), wait: ['맥에서도 눌러 주세요', '맥 화면에서 ‘맞음’을 누르면 끝나요.'], done: ['맥과 연결됐어요', ''], off: ['맥에서 한 번만 눌러 주세요', '맥 화면 맨 위의 이음 아이콘을 누르고 ‘새 기기 연결…’을 고르세요.'] },
    };
    const show = (who, state) => {
      const el = card[who], head = el.querySelector('.ask__head'), t = says[who][state].slice();
      if (el.dataset.state === state) return;
      if (who === 'win' && state === 'done') t[1] = '맥 화면 ' + (side[room && room.dataset.pos] || side.right) + ' 끝으로 마우스를 밀면 이 화면으로 넘어와요.';   // 위에서 고른 모니터 자리를 따른다
      head.querySelector('b').textContent = t[0]; head.querySelector('p').textContent = t[1];
      el.dataset.state = state;
      head.classList.remove('is-swap'); void head.offsetWidth; head.classList.add('is-swap');
    };
    const both = (state) => { show('mac', state); show('win', state); };
    const ok = { mac: false, win: false };
    box.addEventListener('click', (e) => {
      const b = e.target.closest('button'); if (!b || !box.contains(b)) return;
      const who = b.closest('[data-ask]').dataset.ask, other = who === 'mac' ? 'win' : 'mac', had = document.activeElement === b;
      let next;   // 누른 단추가 사라지므로, 다음에 누를 단추로 초점을 옮긴다
      if (b.value === 'again') {
        ok.mac = ok.win = false; both('ask'); box.classList.remove('is-held');
        box.querySelector('[data-digits]').dispatchEvent(new Event('reroll'));
        next = card[who].querySelector('button[value="yes"]');
      } else if (b.value === 'no') {
        box.classList.add('is-held'); both('off'); next = card[who].querySelector('.ask__again');
      } else {
        box.classList.add('is-held'); ok[who] = true;
        if (ok[other]) { both('done'); next = card[who].querySelector('.ask__again'); }
        else { show(who, 'wait'); next = card[other].querySelector('button[value="yes"]'); }
      }
      if (had && next) next.focus({ preventScroll: true });
    });
  });

  // 밝은 화면·어두운 화면 바꾸기: 고른 쪽을 기억해 두고, 다음에 열 때도 그대로 보여 준다
  const root = document.documentElement;
  document.querySelectorAll('[data-mode-toggle]').forEach((b) => {
    const tint = document.querySelector('meta[name="theme-color"]');
    const sync = () => {
      b.setAttribute('aria-label', root.dataset.theme === 'dark' ? '밝은 화면으로 바꾸기' : '어두운 화면으로 바꾸기');
      if (tint) tint.content = getComputedStyle(document.body).backgroundColor;
    };
    sync();
    let now = root.dataset.theme === 'dark' ? 'dark' : 'light';   // 바뀌는 중에 또 눌러도 헷갈리지 않게 따로 기억한다
    b.addEventListener('click', () => {
      const next = now = now === 'dark' ? 'light' : 'dark';
      const apply = () => { root.dataset.theme = next; sync(); };
      try { localStorage.setItem('ieum-theme', next); } catch (e) { /* 저장이 막힌 브라우저에서는 이번 화면에서만 바꾼다 */ }
      if (document.startViewTransition && !calm) document.startViewTransition(apply).ready.catch(() => {}); else apply();
    });
  });

  // 위쪽 메뉴: 내용이 밑으로 지나가기 시작하면 가는 선이 생긴다
  const top = document.querySelector('.top');
  if (top) {
    const stuck = () => top.classList.toggle('is-stuck', scrollY > 8);
    addEventListener('scroll', stuck, { passive: true }); stuck();
  }

  // 스크롤해서 보이는 순간 한 번, 아래에서 살짝 올라오며 나타난다
  if (!calm) {
    document.documentElement.classList.add('js');
    const blocks = 'h1, h2, .lead, .actions, .note, .seg, .stage, .map, .flow > li, .more__list > li, .rows, .closing, .pair__col';
    const seen = new IntersectionObserver((es) => es.forEach((e) => {
      if (e.isIntersecting) { e.target.classList.add('is-in'); seen.unobserve(e.target); }
    }), { threshold: 0, rootMargin: '0px 0px 8% 0px' });
    document.querySelectorAll('main section').forEach((sec) => {
      let d = 0;
      sec.querySelectorAll(blocks).forEach((el) => {
        if (el.parentElement.closest('[data-reveal]')) return;
        el.setAttribute('data-reveal', ''); el.style.setProperty('--d', Math.min(d++, 3)); seen.observe(el);
      });
    });
  }
})();
