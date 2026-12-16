/* Presentation and device status only. No credentials, API calls or offline data storage. */
(function(){
  'use strict';
  function update(){
    var d=document, nav=d.querySelector('.af-mobile-nav');
    d.body.classList.toggle('af-mobile-shell',!!nav);
    var state=d.getElementById('af-network-state');
    if(state)state.textContent=navigator.onLine?'Online — network access detected':'Offline — reconnect to use the application';
    var mode=d.documentElement.dataset.afTheme||'SYSTEM';
    d.querySelectorAll('[data-af-theme-choice]').forEach(function(b){b.setAttribute('aria-pressed',String(b.dataset.afThemeChoice===mode));});
    var status=d.getElementById('af-install-state');
    if(status){
      var pwa=window.apex&&apex.pwa;
      var standalone=window.matchMedia('(display-mode: standalone)').matches||navigator.standalone===true;
      status.textContent=standalone?'Opened in installed app mode.':'Use Install app or your browser’s Add to Home Screen option.';
      if(!standalone&&pwa&&typeof pwa.isInstallable==='function')pwa.isInstallable().then(function(ok){if(ok)status.textContent='Your browser offers installation.';}).catch(function(){});
    }
  }
  document.addEventListener('click',function(e){
    var b=e.target.closest('[data-af-theme-choice]');
    if(b&&window.AF){AF.applyTheme(b.dataset.afThemeChoice);update();}
  });
  window.addEventListener('online',update);window.addEventListener('offline',update);
  if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',update);else update();
})();
