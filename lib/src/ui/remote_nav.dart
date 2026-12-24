/// Steers the speaker's phone page with a TV remote: four arrows and OK.
///
/// The page is built for fingers, and a web view's own arrow handling differs
/// from TV to TV (and is off on a device with a touch screen). So the app
/// keeps the keys and this script moves a visible frame over the page's
/// buttons. The frame and the choice live in the page; the app only sends
/// "down" or "ok" and hears what is left for it to do.
library;

import 'dart:convert';

/// The keys the page understands: the arrows, OK and the playback keys.
enum RemoteKey { up, down, left, right, ok, playPause, next, previous, stop }

/// What a key did, as far as the app has to act on it.
sealed class RemoteAnswer {
  const RemoteAnswer();
}

/// The page took the key.
class RemoteDone extends RemoteAnswer {
  const RemoteDone();
}

/// Nothing further up on the page: the app's own bar is next.
class RemoteEdge extends RemoteAnswer {
  const RemoteEdge();
}

/// OK on a text field: the app asks for the text, a TV has no keyboard that
/// reaches a field inside the page.
class RemoteText extends RemoteAnswer {
  const RemoteText(this.label, this.value);
  final String label;
  final String value;
}

/// OK on a drop-down: the app shows its choices.
class RemoteChoice extends RemoteAnswer {
  const RemoteChoice(this.label, this.options, this.selected);
  final String label;
  final List<String> options;
  final int selected;
}

/// Sends [key] to the page. The script is part of every call, so it works on
/// a page that was just loaded; it installs itself once.
String remoteKeyScript(RemoteKey key) =>
    "(function(){try{$_install;return window.__strRemote.key('${key.name}');}"
    "catch(e){return '{\"r\":\"edge\"}';}})()";

/// Puts the frame on the page's first button when none has it.
const remoteEnterScript =
    "(function(){try{$_install;return window.__strRemote.enter();}catch(e){return '';}})()";

/// Takes the frame off the page while the app's own bar has the focus.
const remoteLeaveScript =
    "(function(){try{if(window.__strRemote)window.__strRemote.leave();}catch(e){}return '';})()";

/// Hands [text] to the field [RemoteText] was about.
String remoteTextScript(String text) =>
    "(function(){try{window.__strRemote.text(${_js(text)});}catch(e){}return '';})()";

/// Picks entry [index] of the drop-down [RemoteChoice] was about.
String remoteChoiceScript(int index) =>
    "(function(){try{window.__strRemote.choose($index);}catch(e){}return '';})()";

/// A JavaScript string literal. U+2028 and U+2029 end a line in older
/// engines.
String _js(String s) => jsonEncode(s)
    .replaceAll('\u2028', r'\u2028')
    .replaceAll('\u2029', r'\u2029');

/// Reads the page's answer. Android wraps the returned text in quotes once
/// more, iOS does not. Anything unreadable counts as done.
RemoteAnswer parseRemoteAnswer(Object? raw) {
  Object? m = raw;
  for (var i = 0; i < 2 && m is String; i++) {
    try {
      m = jsonDecode(m);
    } on FormatException {
      return const RemoteDone();
    }
  }
  if (m is! Map) return const RemoteDone();
  final label = '${m['label'] ?? ''}';
  switch (m['r']) {
    case 'edge':
      return const RemoteEdge();
    case 'text':
      return RemoteText(label, '${m['value'] ?? ''}');
    case 'choice':
      final o = m['options'];
      final i = m['index'];
      if (o is! List || o.isEmpty) return const RemoteDone();
      return RemoteChoice(
          label, [for (final x in o) '$x'], i is int ? i : -1);
  }
  return const RemoteDone();
}

const _install = r'''
if(!window.__strRemote)window.__strRemote=(function(){
  var cur=null,last=null,held=null;
  var SEL='a[href],button,select,input,textarea,summary,[role=button],[role=menuitem],[role=slider],[tabindex="0"]';
  var st=document.createElement('style');
  st.textContent='.str-remote{outline:4px solid #2f80ed!important;outline-offset:2px!important;box-shadow:0 0 0 2px #fff!important}';
  (document.head||document.documentElement).appendChild(st);
  function ok(el){
    if(!el.isConnected||el.disabled||el.type==='hidden'||el.getAttribute('aria-disabled')==='true')return false;
    if(el.closest('[hidden],[inert],[aria-hidden=true]'))return false;
    var r=el.getBoundingClientRect();
    if(r.width<4||r.height<4)return false;
    return getComputedStyle(el).visibility!=='hidden';
  }
  function all(){return Array.prototype.filter.call(document.querySelectorAll(SEL),ok);}
  // The layer an element scrolls with: the page, or the bar that stands still.
  function layer(el){
    for(var e=el;e&&e!==document.documentElement;e=e.parentElement){
      var p=getComputedStyle(e).position;
      if(p==='fixed'||p==='sticky')return e;
    }
    return null;
  }
  function box(el){var r=el.getBoundingClientRect();return{l:r.left,r:r.right,t:r.top,b:r.bottom,x:(r.left+r.right)/2,y:(r.top+r.bottom)/2};}
  function vh(){return window.innerHeight;}
  function mark(el){
    if(cur&&cur!==el)cur.classList.remove('str-remote');
    cur=el;
    if(!el)return;
    el.classList.add('str-remote');
    if(!layer(el)){
      var b=box(el),pad=vh()*0.22;
      if(b.t<pad)window.scrollBy(0,b.t-pad);
      else if(b.b>vh()-pad)window.scrollBy(0,b.b-vh()+pad);
    }
    try{el.focus({preventScroll:true});}catch(e){}
    last=box(el);last.layer=layer(el);
  }
  // The page redraws its keys and lists; the frame stays where it was.
  function here(){
    if(cur&&ok(cur))return cur;
    if(!last)return null;
    var best=null,d=1e9;
    all().forEach(function(el){
      var b=box(el),n=Math.abs(b.x-last.x)+Math.abs(b.y-last.y)+(layer(el)===last.layer?0:2000);
      if(n<d){d=n;best=el;}
    });
    if(cur)cur.classList.remove('str-remote');
    cur=null;
    return best;
  }
  function inner(el,list){return list.some(function(o){return o!==el&&o.contains(el);});}
  function gap(a0,a1,b0,b1){return Math.max(0,b0-a1,a0-b1);}
  function next(from,dir,list){
    var f=box(from),best=null,d=1e9,side=dir==='left'||dir==='right';
    list.forEach(function(el){
      if(el===from)return;
      // Up and down go from key to key; a button ON a key is one to the right.
      if(!side&&inner(el,list))return;
      if(!side&&el.contains(from))return;
      var b=box(el),along,across;
      if(side){
        along=dir==='right'?b.l-f.r:f.l-b.r;
        across=gap(f.t,f.b,b.t,b.b);
        // Sideways never leaves the row: a button on a key counts as one.
        if(across>0)return;
        if(along<0){along=dir==='right'?b.x-f.x:f.x-b.x;if(along<=8||!(from.contains(el)||el.contains(from)||b.l<f.r&&f.l<b.r))return;}
        across=Math.abs(b.y-f.y)/4;
      }else{
        along=dir==='down'?b.t-f.b:f.t-b.b;
        if(along<-6)return;
        across=gap(f.l,f.r,b.l,b.r)*2+Math.abs(b.x-f.x)/6;
      }
      var n=Math.max(0,along)+across;
      if(n<d){d=n;best=el;}
    });
    return best;
  }
  function first(){
    var a=all().filter(function(el){var b=box(el);return !layer(el)&&b.t>=0&&b.b<=vh();});
    return a[0]||all()[0]||null;
  }
  function move(dir){
    var from=here();
    if(!from){mark(first());return 'done';}
    if(from!==cur){mark(from);return 'done';}
    if(from.type==='range'&&(dir==='left'||dir==='right')){
      var step=(+from.step||1)*(from.max-from.min>40?2:1);
      from.value=+from.value+(dir==='right'?step:-step);
      from.dispatchEvent(new Event('input',{bubbles:true}));
      held=from;clearTimeout(from.__strT);
      from.__strT=setTimeout(function(){from.dispatchEvent(new Event('change',{bubbles:true}));},400);
      return 'done';
    }
    if(from.getAttribute('role')==='slider'&&(dir==='left'||dir==='right')){
      from.dispatchEvent(new KeyboardEvent('keydown',{key:dir==='right'?'ArrowRight':'ArrowLeft',bubbles:true,cancelable:true}));
      return 'done';
    }
    var L=layer(from),a=all();
    var same=next(from,dir,a.filter(function(el){return layer(el)===L;}));
    if(same){
      // Text without buttons in between: show it before jumping past it.
      if(!L&&(dir==='down'||dir==='up')){
        var b=box(same),far=dir==='down'?b.t-vh():-b.b;
        if(far>vh()*0.5){window.scrollBy(0,(dir==='down'?1:-1)*vh()*0.6);return 'done';}
      }
      mark(same);return 'done';
    }
    if(dir==='left'||dir==='right')return 'done';
    var down=dir==='down',y=window.scrollY;
    if(!L){
      window.scrollBy(0,(down?1:-1)*vh()*0.6);
      if(Math.abs(window.scrollY-y)>4)return 'done';
      var bars=a.filter(function(el){return layer(el)&&(box(el).y>vh()/2)===down;});
      if(bars.length){var n=next(from,dir,bars)||bars[0];mark(n);return 'done';}
      return down?'done':'edge';
    }
    var top=box(L).y<vh()/2;
    if(top!==down){
      // The end of the screen: over the edge to the other bar, so the tabs at
      // the bottom are one press away from the header.
      var other=a.filter(function(el){return layer(el)&&layer(el)!==L;});
      if(other.length){
        var on=other.filter(function(el){return el.getAttribute('aria-selected')==='true'||el.getAttribute('aria-current')||/\b(on|active|sel)\b/.test(el.className);});
        mark(on[0]||other[0]);return 'done';
      }
      return down?'done':'edge';
    }
    var edge=box(L),free=a.filter(function(el){if(layer(el))return false;var b=box(el);return down?b.b>edge.b+8:b.t<edge.t-8;});
    var n2=next(from,dir,free);
    if(n2){mark(n2);return 'done';}
    var bar2=a.filter(function(el){return layer(el)&&layer(el)!==L;});
    n2=next(from,dir,bar2);
    if(n2){mark(n2);return 'done';}
    return down?'done':'edge';
  }
  function label(el){
    var l=el.getAttribute('aria-label');
    if(!l&&el.id){var e=document.querySelector('label[for="'+el.id+'"]');l=e&&e.textContent;}
    return (l||el.placeholder||el.title||'').trim();
  }
  function press(){
    var el=here();
    if(!el){mark(first());return {r:'done'};}
    if(el!==cur){mark(el);return {r:'done'};}
    if(el.tagName==='SELECT'){
      held=el;
      return {r:'choice',label:label(el),index:el.selectedIndex,options:Array.prototype.map.call(el.options,function(o){return o.text;})};
    }
    if(el.tagName==='TEXTAREA'||el.tagName==='INPUT'&&!/^(checkbox|radio|button|submit|range|file)$/.test(el.type)){
      held=el;return {r:'text',label:label(el),value:el.value};
    }
    if(el.type==='range')return {r:'done'};
    el.click();
    // A tab: on to what it opened.
    if(el.getAttribute('role')==='tab')setTimeout(function(){if(cur===el){var f=first();if(f)mark(f);}},150);
    return {r:'done'};
  }
  function tell(el){
    el.dispatchEvent(new Event('input',{bubbles:true}));
    el.dispatchEvent(new Event('change',{bubbles:true}));
  }
  var MEDIA={playPause:'btnPause',next:'btnNext',previous:'btnPrev',stop:'btnStop'};
  function media(k){var b=document.getElementById(MEDIA[k]);if(b&&!b.disabled)b.click();return {r:'done'};}
  var due=0;
  new MutationObserver(function(){
    if(!cur||due||cur.classList.contains('str-remote')&&ok(cur))return;
    due=setTimeout(function(){due=0;if(!last||!cur)return;var el=here();if(el){cur=el;el.classList.add('str-remote');}},60);
  }).observe(document.body,{childList:true,subtree:true,attributes:true,attributeFilter:['class','hidden']});
  return {
    key:function(k){return JSON.stringify(MEDIA[k]?media(k):k==='ok'?press():{r:move(k)});},
    enter:function(){var el=here()||first();mark(el);return '';},
    leave:function(){if(cur)cur.classList.remove('str-remote');cur=null;},
    text:function(v){
      if(!held||!held.isConnected)return;
      held.value=v;tell(held);
      if(held.type==='search')held.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true}));
    },
    choose:function(i){if(held&&held.isConnected&&held.options&&held.options[i]){held.selectedIndex=i;tell(held);}}
  };
})()''';
