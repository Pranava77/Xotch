import Foundation

/// The page on the phone. Everything is in it, because a phone on this network
/// may have no internet. It's the same page as WinNotch's.
enum PhonePage {
    static func html(computer: String, key: String) -> String {
        let name = computer.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        return template.replacingOccurrences(of: "{key}", with: key).replacingOccurrences(of: "{computer}", with: name)
    }

    private static let template = #"""
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>Send to {computer}</title><link rel="icon" href="data:,">
<style>
:root{color-scheme:dark}*{box-sizing:border-box}
body{margin:0;min-height:100vh;min-height:100dvh;background:#0b0b0d;color:#fff;font:17px/1.4 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;
padding:calc(28px + env(safe-area-inset-top)) 20px calc(28px + env(safe-area-inset-bottom));display:flex;flex-direction:column;align-items:center}
main{width:100%;max-width:460px}h1{font-size:26px;line-height:1.2;margin:0 0 6px;overflow-wrap:anywhere}p{margin:0 0 24px;color:#a6a6ae}
.pick{position:relative;display:block;background:#0a84ff;border-radius:16px;padding:18px;text-align:center;font-weight:600;font-size:18px;margin-bottom:12px}
.pick.more{background:#26262b}.pick:active{opacity:.75}.pick input{position:absolute;inset:0;width:100%;height:100%;opacity:0;font-size:0}
.pick:focus-within{outline:2px solid #fff;outline-offset:3px}
ul{list-style:none;margin:20px 0 0;padding:0}li{background:#19191d;border-radius:14px;padding:14px 16px;margin-bottom:8px}
.row{display:flex;gap:12px;justify-content:space-between}.name{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.state{color:#a6a6ae;flex:none;font-variant-numeric:tabular-nums}.ok .state{color:#30d158}.bad .state{color:#ff9f0a}
.bar{height:5px;border-radius:3px;background:#3a3a41;margin-top:10px;overflow:hidden}.bar i{display:block;height:100%;width:0;background:#0a84ff}
.ok .bar,.bad .bar{display:none}
</style></head><body><main>
<h1>Send to {computer}</h1><p>Files go straight to this Mac over your Wi-Fi and land in Downloads.</p>
<label class="pick">Choose photos or videos<input type="file" accept="image/*,video/*" multiple></label>
<label class="pick more">Choose files<input type="file" multiple></label>
<ul id="list" aria-live="polite"></ul></main>
<script>
const list=document.getElementById('list');let queue=Promise.resolve(),lock=null;
async function awake(){try{lock=await navigator.wakeLock?.request('screen')}catch{}}
function send(file){
  const li=document.createElement('li');li.innerHTML='<div class="row"><span class="name"></span><span class="state">Waiting</span></div><div class="bar"><i></i></div>';
  li.querySelector('.name').textContent=file.name;list.prepend(li);
  const state=li.querySelector('.state'),bar=li.querySelector('i');
  queue=queue.then(()=>new Promise(done=>{
    const x=new XMLHttpRequest();
    x.upload.onprogress=e=>{if(e.lengthComputable&&e.total){const p=Math.floor(e.loaded/e.total*100);bar.style.width=p+'%';state.textContent=p+'%'}};
    x.onload=()=>{li.className=x.status===200?'ok':'bad';state.textContent=x.status===200?'Sent':x.status===507?'Mac is full':'Not sent';done()};
    x.onerror=()=>{li.className='bad';state.textContent='Not sent. Scan the code again';done()};
    x.open('POST','/{key}/file?name='+encodeURIComponent(file.name));x.setRequestHeader('Content-Type','application/octet-stream');x.send(file);
  }));
}
for(const i of document.querySelectorAll('input'))i.onchange=()=>{awake();[...i.files].forEach(send);i.value=''};
</script></body></html>
"""#
}
