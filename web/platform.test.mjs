import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
const js = readFileSync(new URL('../site/assets/js/platform.js', import.meta.url),'utf8');
let passed=0;
for (const [platform,userAgent,client,search,expected] of [
  ['Win32','Windows NT 10.0',null,'',true],
  ['Win32','',{platform:'Windows',mobile:false},'',true],
  ['','Mozilla/5.0 (Windows NT 10.0; Win64; x64)',null,'',true],
  ['Win64','Windows NT 10.0',null,'?platform=mac',false],
  ['MacIntel','Macintosh',null,'',false],
  ['MacIntel','iPad',null,'',false],
  ['Linux x86_64','Linux',null,'',false],
  ['Win32','Windows Phone',null,'',false],
  ['Win32','Windows NT',{platform:'Android',mobile:true},'',false],
  ['','',null,'',false],
]) {
  const classes=new Set();
  runInNewContext(js,{ URLSearchParams, location:{search}, navigator:{platform,userAgent,userAgentData:client},
    document:{documentElement:{classList:classes}} });
  assert.equal(classes.has('windows-pc'),expected,platform+' '+search); passed++;
}
for (const file of ['index.html','guide.html']) {
  const html=readFileSync(new URL('../site/'+file,import.meta.url),'utf8');
  assert.match(html,/class="[^"]*win-primary" href="https:\/\/openiteration\.github\.io\/PerfLimiter-Windows\/#download"/);
  for (const [a] of html.matchAll(/<a [^>]*data-download[^>]*>/g)) assert.match(a,/PerfLimiter\/releases\/latest"/);
  assert.ok(!/chatgpt\.site/.test(html));
  assert.ok(!/<a [^>]*PerfLimiter-Windows[^>]*data-download/.test(html));
}
console.log(passed+' platform checks and two Mac download pages passed');
