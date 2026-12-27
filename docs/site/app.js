'use strict';
const $ = selector => document.querySelector(selector);
const all = selector => [...document.querySelectorAll(selector)];
const svgNS = 'http://www.w3.org/2000/svg';
function line(parent, d, opacity) {
  const path = document.createElementNS(svgNS, 'path');
  path.setAttribute('d', d);
  path.setAttribute('opacity', opacity);
  parent.append(path);
}
const silk = $('.silk');
for (let i = 0; i < 86; i++) {
  const k = i / 85;
  line(silk, `M350 ${660 - 300*k} C770 ${740-690*k} 845 ${-40+940*k} 1490 ${145+250*k}`, 0.09 + 0.38 * Math.pow(1-k,3));
}
const mesh = document.createElementNS(svgNS, 'svg');
mesh.setAttribute('viewBox','0 0 200 100');
mesh.setAttribute('preserveAspectRatio','none');
$('.quota').append(mesh);
for(let i=0;i<18;i++) line(mesh,`M${i*8} -10 C55 50 183 5 209 ${140-i*6}`,0.14);

const examples = [
  ['73%', '3d 17h', '39%', ['Garden planner','65K'], ['Website redesign','24K'], ['Weekly report','11K']],
  ['58%', '2d 8h', '81%', ['Recipe finder','52K'], ['Travel notes','18K'], ['Calendar sync','9K']]
];
const tabs = all('.tabs button');
let provider = 0;
let view = null;
function renderExample() {
  const [weekly,reset,short,...chats] = examples[provider];
  $('#percent').textContent = $('.quota .meter i').style.width = weekly;
  $('#reset').textContent = 'Resets in '+reset;
  $('#short').textContent = short+' left';
  $('#pace').textContent = provider ? 'On track until reset' : 'May run out in 3 days';
  $('#spikes').textContent = provider ? 'Usage spikes' : 'Spikes and retries';
  $('#chat').textContent = tabs[provider].textContent+' · '+chats[0][0];
  $('#spike').textContent = 'Above usual · '+chats[0][1]+' tokens in 5 min';
  $('#overview').hidden = !!view;
  $('#detail').hidden = !view;
  if (!view) return;
  const content = $('#sampleContent');
  content.replaceChildren();
  const add = (tag,text) => {
    const el = document.createElement(tag);
    el.textContent = text;
    content.append(el);
    return el;
  };
  if (view === 'week') {
    const [current,previous] = provider ? [90,120] : [100,80];
    add('small','Weekly comparison');
    add('h3',provider ? '25% fewer tokens' : '25% more tokens');
    for (const [label,n] of [['Last 7 days',current],['7 days before',previous]]) {
      add('div',label+' · '+n+'K');
      const bar = add('div','');
      bar.className = 'meter';
      bar.appendChild(document.createElement('i')).style.width = n/Math.max(current,previous)*100+'%';
    }
    add('p',provider ? 'Recipe finder used 30K fewer tokens.' : 'Most of the increase came from work handed to helpers.');
  } else if (view === 'chats') {
    add('small','Usage by chat · Last hour');
    for (const [name,total] of chats) add('div',name).appendChild(document.createElement('b')).textContent = total;
  } else {
    add('small',$('#spikes').textContent);
    add('h3',chats[0][0]);
    add('div',chats[0][1]+' tokens in 5 minutes');
    add('p',provider ? 'Check whether this chat still needs to run.' : 'The same step failed three times. Check the error before trying again.');
  }
}
tabs.forEach((button, i) => button.onclick = () => {
  tabs.forEach(b => b.setAttribute('aria-pressed', b === button));
  provider = i;
  renderExample();
});
all('.route').forEach(button => button.onclick = () => {
  view = button.dataset.view;
  renderExample();
  $('#back').focus({preventScroll:true});
});
$('#back').onclick = () => {
  const trigger = $('[data-view="'+view+'"]');
  view = null;
  renderExample();
  trigger.focus({preventScroll:true});
};

const video = $('video');
const chapters = all('.chapters button');
const sound = $('#sound');
function syncSound() {
  const audible = !video.muted && video.volume > 0;
  sound.setAttribute('aria-pressed', String(audible));
  sound.querySelector('span').textContent = audible ? 'Sound on' : 'Sound off';
}
video.addEventListener('volumechange', syncSound);
syncSound();
sound.onclick = () => {
  if (video.muted || video.volume === 0) {
    if (video.volume === 0) video.volume = 0.7;
    video.muted = false;
    if (video.paused) {
      video.play().catch(() => video.focus());
      video.scrollIntoView({block:'center'});
    }
  } else {
    video.muted = true;
  }
};
function play(at) {
  video.currentTime = at;
  video.play().catch(() => video.focus());
  video.scrollIntoView({block:'center'});
}
all('.watch, .alert').forEach(link => link.onclick = event => { event.preventDefault(); play(0); });
chapters.forEach(btn => btn.onclick = () => play(Number(btn.dataset.time)));
video.ontimeupdate = () => chapters.forEach((btn, i) => {
  btn.classList.toggle('active', video.currentTime >= Number(btn.dataset.time) &&
    video.currentTime < Number(chapters[i+1]?.dataset.time ?? 15.6));
});

const repo = 'https://github.com/wtftokens/wtftokens';
const macGuide = repo+'/blob/v0.1.0-beta.11/docs/FIRST-LAUNCH.md';
const platforms = {
  mac: {
    title: 'Mac', requirements: 'Apple M-series chip · macOS 14 or newer',
    file: '/releases/download/v0.1.0-beta.11/wtftokens-0.1.0-beta.11-arm64.dmg',
    warning: 'Apple hasn’t notarized this beta. If macOS can’t verify it, see the <a href="'+macGuide+'">first-launch screenshots</a>. Stop if you see a damage or malware warning.',
    ai: 'Copy the prompt below and paste it into Codex or Claude Code on your Mac. Your assistant will check the download and guide you through setup.',
    steps: ['Open the downloaded .dmg file.', 'Drag wtftokens into Applications and eject the disk image.', 'Open wtftokens from Applications, choose your settings and click Open my menu. Look for W near the clock.'],
    prompt: "Install wtftokens Beta 11 on this Mac. Follow the attached INSTALL.md or\nhttps://github.com/wtftokens/wtftokens/blob/v0.1.0-beta.11/INSTALL.md\nUse only the official Mac installer. Verify its SHA-256 before opening it:\n25b9b72c122c9eb284da242fbf293c899149a84529d4e871bf68620a9f24bf10\nStop if anything is missing, fails verification, or is already installed.\nKeep Mac security and my settings intact. Let me handle any prompts.\nExplain what you did and where to click next in simple terms.\nIf Apple can't verify the app or you can't confirm it opened, include\nthis exact clickable Markdown link in your reply, outside any code block.\n[See the Mac warning screenshots](https://github.com/wtftokens/wtftokens/blob/v0.1.0-beta.11/docs/FIRST-LAUNCH.md#2-read-the-warning-and-click-done)\nIf macOS reports damage or malware, skip the link and tell me to stop."
  },
  windows: {
    title: 'Windows', requirements: 'Windows 11 · x64',
    file: '/releases/download/windows-v0.1.0-beta.11/wtftokens-0.1.0-beta.11-windows-x64-setup.exe',
    warning: 'This beta is unsigned. If Windows blocks the installer, stop and leave security settings on.',
    ai: ' in Downloads. Then copy the prompt below and paste it into Codex or Claude Code on your PC to check the file before opening it.',
    steps: ['Open the downloaded setup.exe and click Install wtftokens.', 'Choose your settings, then click Open my menu.', 'Look for W beside the clock or under the up arrow.'],
    prompt: "Help me install wtftokens on Windows. Use only the local installer\nwtftokens-0.1.0-beta.11-windows-x64-setup.exe\nExpected SHA-256\n3c1fcb2d567ad1968265bfd258902803ebe54ee4377a2e508a7a3ed217a16039\n\nCheck that this PC runs Windows 11 x64. Stop if wtftokens is already\nrunning, present in Start, or installed under LocalAppData\\Programs\\wtftokens\nor Program Files. Point me to the W near the clock if it's running.\nIf the installer is missing, ambiguous, or a link, stop and ask me to\nselect the original file. Do not download or build anything.\nVerify the entire file with Get-FileHash -Algorithm SHA256 and -LiteralPath.\nIf anything fails or the hash differs, stop without running it.\nAsk me before opening the verified installer once, normally as my user.\nKeep Windows security enabled. Never unblock files, bypass SmartScreen,\napprove prompts, change settings or request passwords or administrator rights.\nIf Windows blocks the app, stop. Explain that this is an unsigned beta\nbuild and include this clickable link outside a code block.\n[Learn about Windows app protection](https://support.microsoft.com/en-us/windows/security/windows-security/app-browser-control-in-the-windows-security-app)\nIf the installer opens, tell me to click Install wtftokens. Let me choose\nthe privacy, Away Mode, alerts and sign-in options, then click Open my menu.\nLeave Claude Connect off. Never edit Claude settings.\nTell me where to find the W in the hidden icons near the clock.\nDistinguish launch requested, installed and opened. Only report success\nafter I confirm the dashboard opened. Keep the instructions short."
  }
};
const modal = $('dialog');
const promptText = $('textarea');
let platform = /Win/i.test(navigator.platform) ? 'windows' : 'mac';
let assisted = true;
function showSetup() {
  const os = platforms[platform];
  all('[data-install]').forEach(tab => tab.setAttribute('aria-pressed',tab.dataset.install === platform));
  $('#title').textContent = assisted ? 'Install with AI' : 'Download wtftokens';
  $('#assistant').hidden = !assisted;
  $('#manual').hidden = $('#download').hidden = assisted;
  $('#switch').textContent = assisted ? 'Prefer to install by hand?' : 'Install with AI instead';
  $('#requirements').textContent = os.requirements+' · Free Beta 11';
  const download = $('#download');
  download.href = repo+os.file;
  download.textContent = 'Download for '+os.title+' ↓';
  $('#security').innerHTML = os.warning;
  const instructions = $('#instructions');
  instructions.textContent = os.ai;
  if (platform === 'windows') {
    const link = document.createElement('a');
    link.href = download.href;
    link.textContent = 'save the Windows installer';
    instructions.prepend('First, ', link);
  }
  promptText.value = os.prompt;
  $('#manual ol').replaceChildren(...os.steps.map(step => {
    const li = document.createElement('li');
    li.textContent = step;
    return li;
  }));
  all('dialog details').forEach(d => d.open = false);
  $('[role=status]').textContent = '';
  modal.scrollTop = 0;
}
all('[data-setup]').forEach(link => link.onclick = event => {
  if(event.metaKey || event.ctrlKey || event.shiftKey || !modal.showModal) return;
  event.preventDefault();
  video.pause();
  assisted = link.dataset.setup === 'ai';
  showSetup();
  modal.showModal();
});
all('[data-install]').forEach(tab => tab.onclick = () => {
  platform = tab.dataset.install;
  showSetup();
});
$('#switch').onclick = () => {
  assisted = !assisted;
  showSetup();
  (assisted ? $('#copy') : $('#download')).focus();
};
$('.close').onclick = () => modal.close();
modal.onclick = event => {
  if (event.target !== modal) return;
  const r = modal.getBoundingClientRect();
  if (event.clientX < r.left || event.clientX > r.right || event.clientY < r.top || event.clientY > r.bottom) modal.close();
};
$('#copy').onclick = async () => {
  try {
    await navigator.clipboard.writeText(promptText.value);
    $('[role=status]').textContent = 'Copied. Paste into Codex or Claude Code.';
  } catch {
    $('#prompt').open = true;
    promptText.select();
    $('[role=status]').textContent = 'Copy the selected text below.';
  }
};

for (const button of all('.budget-switch button')) {
  button.addEventListener('click', () => {
    for (const mode of all('.budget-switch button')) {
      mode.setAttribute('aria-pressed', String(button === mode));
    }
    $('#mode-copy').textContent = button.dataset.mode === 'auto'
      ? 'You get the alert. Because this chat spent its budget quickly, the AI can also get one reminder to finish essential work and tests first.'
      : 'Only you get the alert. Open the chat to check on it or let it keep working.';
  });
}
