// Copy-to-clipboard and the install tabs. Everything else works without JS (all install commands stack).
(() => {
  const status = document.querySelector('[data-copy-status]');
  const RESET_MS = 1800;

  const timers = new WeakMap();

  const announce = (button, label, message) => {
    window.clearTimeout(timers.get(button));
    button.textContent = label;
    if (status) status.textContent = message;
    timers.set(button, window.setTimeout(() => { button.textContent = 'Copy'; }, RESET_MS));
  };

  const selectCommand = (button) => {
    const code = button.closest('.cmd-panel')?.querySelector('.cmd-line');
    if (!code) return;
    const range = document.createRange();
    range.selectNodeContents(code);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
  };

  document.querySelectorAll('[data-copy]').forEach((button) => {
    button.addEventListener('click', async () => {
      try {
        await navigator.clipboard.writeText(button.dataset.copy);
        announce(button, 'Copied', 'Command copied to the clipboard.');
      } catch {
        // Clipboard API blocked (e.g. file:// or an old browser): select the text instead.
        selectCommand(button);
        announce(button, 'Selected', 'Copying was blocked. The command is selected: press Ctrl+C or Command+C to copy it.');
      }
    });
  });
})();

(() => {
  const root = document.querySelector('.cmd');
  const slot = root?.querySelector('[data-tabs-slot]');
  const panels = root ? [...root.querySelectorAll('[data-tab]')] : [];
  if (!slot || panels.length === 0) return;
  document.documentElement.classList.add('js');

  slot.setAttribute('role', 'tablist');
  slot.setAttribute('aria-label', 'Install method');
  const tabs = panels.map((panel, i) => {
    const tab = document.createElement('button');
    tab.type = 'button';
    tab.className = 'tab';
    tab.id = `tab-${panel.dataset.tab}`;
    (panel.dataset.tabIcons || '').split(' ').filter(Boolean).forEach((name) => {
      const icon = document.createElement('span');
      icon.className = `os-ico os-${name}`;
      icon.setAttribute('aria-hidden', 'true');
      tab.append(icon);
    });
    tab.append(document.createTextNode(panel.dataset.tabLabel));
    tab.setAttribute('role', 'tab');
    tab.setAttribute('aria-controls', `panel-${panel.dataset.tab}`);
    panel.id = `panel-${panel.dataset.tab}`;
    panel.setAttribute('role', 'tabpanel');
    panel.setAttribute('aria-labelledby', tab.id);
    tab.addEventListener('click', () => select(i, false));
    slot.append(tab);
    return tab;
  });

  const select = (index, focus) => {
    tabs.forEach((tab, i) => {
      const on = i === index;
      tab.setAttribute('aria-selected', String(on));
      tab.tabIndex = on ? 0 : -1;
      panels[i].hidden = !on;
    });
    if (focus) tabs[index].focus();
  };

  slot.addEventListener('keydown', (event) => {
    const current = tabs.indexOf(document.activeElement);
    if (current < 0) return;
    const step = { ArrowRight: 1, ArrowLeft: -1 }[event.key];
    if (step) {
      event.preventDefault();
      select((current + step + tabs.length) % tabs.length, true);
    } else if (event.key === 'Home' || event.key === 'End') {
      event.preventDefault();
      select(event.key === 'Home' ? 0 : tabs.length - 1, true);
    }
  });

  select(0, false);
})();

// "Everything else" filters. Without JS the buttons stay hidden and every tile shows.
(() => {
  const bar = document.querySelector('[data-filters]');
  const tiles = [...document.querySelectorAll('.tile')];
  const status = document.querySelector('[data-more-status]');
  if (!bar || tiles.length === 0) return;
  document.documentElement.classList.add('js');

  bar.addEventListener('click', (event) => {
    const chip = event.target.closest('[data-filter]');
    if (!chip) return;
    const key = chip.dataset.filter;
    bar.querySelectorAll('[data-filter]').forEach((c) => c.setAttribute('aria-pressed', String(c === chip)));
    let shown = 0;
    tiles.forEach((tile) => {
      tile.hidden = key !== 'all' && tile.dataset.cat !== key;
      if (!tile.hidden) shown += 1;
    });
    if (status) status.textContent = `Showing ${shown} of ${tiles.length} features.`;
  });
})();
