(function(){
  var reduce=matchMedia("(prefers-reduced-motion: reduce)").matches;
  var fig=document.getElementById("fig");
  if(fig){
    var stamp=document.getElementById("stamp"),trk=document.getElementById("trk");
    var fmt=function(n){return "\u00a3"+n.toLocaleString("en-GB",{minimumFractionDigits:2,maximumFractionDigits:2})};
    if(!reduce){
      stamp.className="stamp";var S=14820,T=3200,t0=null;
      fig.textContent=fmt(S);trk.style.width="100%";
      var step=function(ts){if(t0===null)t0=ts+500;var p=Math.max(0,Math.min(1,(ts-t0)/T)),e=1-Math.pow(1-p,3);
        fig.textContent=fmt(Math.round(S*(1-e)*100)/100);trk.style.width=(100*(1-e))+"%";
        if(p<1)requestAnimationFrame(step);else{void stamp.offsetWidth;stamp.className="stamp on"}};
      requestAnimationFrame(step);
    }
  }
  var items=document.querySelectorAll(".item[data-k]"),wins=document.querySelectorAll(".prev .win[data-k]");
  function show(k){items.forEach(function(i){i.classList.toggle("on",i.dataset.k===k)});wins.forEach(function(w){w.classList.toggle("on",w.dataset.k===k)})}
  items.forEach(function(i){["mouseenter","focus"].forEach(function(ev){i.addEventListener(ev,function(){show(i.dataset.k)})})});
  if(items.length)show("dmpverge");
})();
