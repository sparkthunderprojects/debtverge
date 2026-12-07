(function(){
  if(matchMedia("(prefers-reduced-motion: reduce)").matches)return;
  var hero=document.querySelector(".hero");if(!hero)return;
  var els=hero.querySelectorAll("[data-d]"),box=hero.querySelector(".art,.pa"),raf=0;
  hero.addEventListener("pointermove",function(e){
    var r=box.getBoundingClientRect(),mx=(e.clientX-(r.left+r.width/2))/r.width,my=(e.clientY-(r.top+r.height/2))/r.height;
    if(!raf)raf=requestAnimationFrame(function(){raf=0;els.forEach(function(el){var d=+el.dataset.d;el.style.translate=(-mx*d)+"px "+(-my*d)+"px"})});
  });
})();
