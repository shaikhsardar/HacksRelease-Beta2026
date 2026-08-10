const root=document.documentElement;
const themeButton=document.querySelector('#themeToggle');
const savedTheme=localStorage.getItem('hacksrelease-theme');
if(savedTheme)root.dataset.theme=savedTheme;
function syncTheme(){const light=root.dataset.theme==='light';document.querySelector('.sun').style.display=light?'block':'none';document.querySelector('.moon').style.display=light?'none':'block';themeButton.setAttribute('aria-label',light?'Switch to dark theme':'Switch to light theme');}
themeButton.addEventListener('click',()=>{root.dataset.theme=root.dataset.theme==='dark'?'light':'dark';localStorage.setItem('hacksrelease-theme',root.dataset.theme);syncTheme();});syncTheme();
const menuButton=document.querySelector('#menuButton');const nav=document.querySelector('#primaryNav');menuButton.addEventListener('click',()=>{const open=nav.classList.toggle('open');menuButton.setAttribute('aria-expanded',open);});
const progress=document.querySelector('#readingProgress');addEventListener('scroll',()=>{const max=document.documentElement.scrollHeight-innerHeight;progress.style.width=`${max?scrollY/max*100:0}%`;},{passive:true});
const words=document.querySelector('.article-content').textContent.trim().split(/\s+/).length;document.querySelector('#readTime').textContent=`${Math.max(1,Math.ceil(words/220))} min read`;
