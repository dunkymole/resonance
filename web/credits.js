(() => {
  'use strict';
  const disclosure = document.getElementById('soundCredits');
  const list = document.getElementById('creditList');
  const status = document.getElementById('creditStatus');
  let loading = false;

  function link(title, url) {
    const anchor = document.createElement('a');
    anchor.href = url;
    anchor.textContent = title;
    return anchor;
  }

  function render(credits) {
    const entries = document.createDocumentFragment();
    for (const credit of credits) {
      const names = document.createElement('dt');
      names.textContent = credit.uses.map(use => use.label).join(' · ');
      const description = document.createElement('dd');
      description.append(link(credit.title, credit.sourceUrl), ' by '+credit.author+' · ',
        link(credit.license, credit.licenseUrl));
      const adaptation = document.createElement('p');
      adaptation.textContent = credit.adaptation;
      description.append(adaptation);
      if (credit.via.length) {
        const sources = document.createElement('p');
        sources.append('Via ');
        credit.via.forEach((source, index) => {
          if (index) sources.append(', ');
          sources.append(link(source.title, source.url));
        });
        description.append(sources);
      }
      entries.append(names, description);
    }
    list.replaceChildren(entries);
  }

  disclosure.addEventListener('toggle', async () => {
    if (!disclosure.open || loading || list.children.length) return;
    loading = true;
    status.textContent = 'Loading audio credits…';
    try {
      const response = await fetch('App/sound-credits.json');
      if (!response.ok) throw new Error('Credits unavailable');
      render(await response.json());
      status.textContent = '';
    } catch {
      status.textContent = 'Audio credits could not be loaded. Close and reopen to try again.';
    } finally {
      loading = false;
    }
  });
})();
