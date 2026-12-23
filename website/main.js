// DiskScout website: screenshot tabs and the optional "buy me a coffee" download dialog.
// Without JavaScript every screenshot is shown and Download is a plain link.
(() => {
  const downloadURL = document.querySelector('meta[name="ds-download"]').content;

  // Screenshots: show a placeholder for any image that hasn't been added yet.
  const tabs = [...document.querySelectorAll('.tabs [role="tab"]')];
  const panels = tabs.map((tab) => document.getElementById(tab.getAttribute('aria-controls')));

  panels.forEach((panel, i) => {
    const frame = panel.querySelector('.frame');
    const img = panel.querySelector('img');
    frame.dataset.label = tabs[i].textContent.trim();
    const markMissing = () => panel.classList.add('missing');
    img.addEventListener('error', markMissing);
    if (img.complete && img.naturalWidth === 0) markMissing();
  });

  function select(index, focus) {
    tabs.forEach((tab, i) => {
      const selected = i === index;
      tab.setAttribute('aria-selected', String(selected));
      tab.tabIndex = selected ? 0 : -1;
      panels[i].hidden = !selected;
      if (selected) panels[i].querySelector('img').loading = 'eager';
    });
    if (focus) tabs[index].focus();
  }

  tabs.forEach((tab, i) => {
    tab.addEventListener('click', () => select(i));
    tab.addEventListener('keydown', (event) => {
      const last = tabs.length - 1;
      const next = { ArrowRight: i === last ? 0 : i + 1, ArrowLeft: i === 0 ? last : i - 1, Home: 0, End: last }[event.key];
      if (next === undefined) return;
      event.preventDefault();
      select(next, true);
    });
  });
  if (tabs.length) select(0);

  // Copy buttons for the Homebrew command.
  document.querySelectorAll('[data-copy]').forEach((button) => {
    button.addEventListener('click', async () => {
      try {
        await navigator.clipboard.writeText(button.dataset.copy);
        button.textContent = 'Copied';
      } catch {
        button.textContent = 'Press ⌘C';
        const range = document.createRange();
        range.selectNodeContents(button.previousElementSibling);
        getSelection().removeAllRanges();
        getSelection().addRange(range);
      }
      setTimeout(() => { button.textContent = 'Copy'; }, 1600);
    });
  });

  // Download: offer an optional coffee first. Both choices download the same file.
  const dialog = document.getElementById('download-dialog');
  if (!dialog || typeof dialog.showModal !== 'function') return;

  const started = (withCoffee) => {
    dialog.dataset.state = 'started';
    dialog.dataset.coffee = withCoffee ? 'yes' : 'no';
  };

  document.querySelectorAll('[data-download]').forEach((link) => {
    link.addEventListener('click', (event) => {
      // Let modified clicks (new tab, copy link, etc.) behave like a normal link.
      if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      dialog.dataset.state = 'choose';
      dialog.dataset.coffee = 'no';
      dialog.showModal();
    });
  });

  dialog.querySelector('[data-coffee]').addEventListener('click', (event) => {
    event.preventDefault();
    window.open(event.currentTarget.href, '_blank', 'noopener');
    window.location.href = downloadURL;
    started(true);
  });

  // A normal link: the browser downloads the file and this page stays open.
  dialog.querySelector('[data-plain-download]').addEventListener('click', () => started(false));

  dialog.querySelectorAll('[data-close]').forEach((link) => link.addEventListener('click', () => dialog.close()));

  // Clicking the dimmed backdrop closes the dialog.
  dialog.addEventListener('click', (event) => {
    if (event.target !== dialog) return;
    const box = dialog.getBoundingClientRect();
    const inside = event.clientX >= box.left && event.clientX <= box.right && event.clientY >= box.top && event.clientY <= box.bottom;
    if (!inside) dialog.close();
  });
})();
