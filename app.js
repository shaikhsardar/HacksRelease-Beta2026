let articles=[];
let activeFilter=new URLSearchParams(location.search).get('category')||'all';
let visibleLimit=18;

const grid=document.querySelector('#articleGrid');
const empty=document.querySelector('#emptyState');
const search=document.querySelector('#articleSearch');
const filters=document.querySelector('#filters');
const loadMore=document.querySelector('#loadMore');

const escapeHtml=value=>String(value??'').replace(/[&<>'"]/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;',"'":'&#39;','"':'&quot;'}[char]));
const initials=name=>name.split(/\s+/).map(word=>word[0]).join('').slice(0,2).toUpperCase();
const readTime=excerpt=>`${Math.max(2,Math.ceil((excerpt?.split(/\s+/).length||0)/35))} min`;
const assetUrl=value=>value?.startsWith('/')?`.${value}`:value;

function setupFilters(){
  const counts=new Map();
  articles.forEach(article=>article.categories.forEach(category=>counts.set(category.slug,{...category,count:(counts.get(category.slug)?.count||0)+1})));
  const categoryButtons=[...counts.values()].filter(item=>item.slug!=='uncategorized').sort((a,b)=>b.count-a.count).slice(0,7);
  filters.innerHTML=`<button data-filter="all" type="button">All releases <span>${articles.length}</span></button>`+categoryButtons.map(category=>`<button data-filter="${escapeHtml(category.slug)}" type="button">${escapeHtml(category.name)} <span>${category.count}</span></button>`).join('');
  filters.querySelectorAll('button').forEach(button=>button.classList.toggle('active',button.dataset.filter===activeFilter));
}

function matchingArticles(){
  const query=search.value.trim().toLowerCase();
  return articles.filter(article=>(activeFilter==='all'||article.categories.some(category=>category.slug===activeFilter))&&`${article.title} ${article.excerpt} ${article.author} ${article.categories.map(c=>c.name).join(' ')}`.toLowerCase().includes(query));
}

function renderArticles(reset=true){
  if(reset)visibleLimit=18;
  const matches=matchingArticles();
  const visible=matches.slice(0,visibleLimit);
  grid.innerHTML=visible.map((article,index)=>{
    const category=article.categories.find(item=>item.slug!=='uncategorized')||article.categories[0]||{name:'Cybersecurity'};
    const artClass=['cloud','threats','appsec','human'][index%4];
    const imageStyle=article.featuredImage?` style="background-image:linear-gradient(0deg,rgba(4,15,23,.18),rgba(4,15,23,.05)),url('${escapeHtml(assetUrl(article.featuredImage))}')"`:'';
    return `<article class="article-card reveal" style="transition-delay:${Math.min(index*35,175)}ms">
      <a class="card-art ${article.featuredImage?'has-image':`art-${artClass}`}" href=".${escapeHtml(article.url)}" aria-label="Read ${escapeHtml(article.title)}"${imageStyle}></a>
      <div class="card-body"><div class="card-meta"><span>${escapeHtml(category.name)}</span><span>${readTime(article.excerpt)}</span></div><h3><a href=".${escapeHtml(article.url)}">${escapeHtml(article.title)}</a></h3><p>${escapeHtml(article.excerpt)}</p><div class="card-footer"><span>${escapeHtml(article.author)} · ${escapeHtml(article.displayDate)}</span><a href=".${escapeHtml(article.url)}" aria-label="Read ${escapeHtml(article.title)}">↗</a></div></div>
    </article>`;
  }).join('');
  empty.hidden=matches.length>0;
  loadMore.hidden=visible.length>=matches.length||matches.length===0;
  observeReveals();
}

function setupLead(){
  const article=articles[0];if(!article)return;
  const category=article.categories.find(item=>item.slug!=='uncategorized')||article.categories[0]||{name:'Latest release'};
  document.querySelector('#postCount').textContent=articles.length.toLocaleString();
  document.querySelector('#latestDate').textContent=article.displayDate;
  document.querySelector('#leadCategory').textContent=category.name;
  document.querySelector('#leadReadTime').textContent=readTime(article.excerpt)+' read';
  document.querySelector('#leadTitle').textContent=article.title;
  document.querySelector('#leadExcerpt').textContent=article.excerpt;
  document.querySelector('#leadAuthor').textContent=article.author;
  document.querySelector('#leadAvatar').textContent=initials(article.author);
  document.querySelector('#leadDate').textContent=`HacksRelease · ${article.displayDate}`;
  document.querySelector('#leadLink').href=`.${article.url}`;
  const visual=document.querySelector('.lead-visual');
  if(article.featuredImage){visual.style.backgroundImage=`linear-gradient(90deg,rgba(4,15,23,.22),rgba(4,15,23,.5)),url('${assetUrl(article.featuredImage)}')`;visual.style.backgroundSize='cover';visual.style.backgroundPosition='center';}
}

filters.addEventListener('click',event=>{
  const button=event.target.closest('button');if(!button)return;
  activeFilter=button.dataset.filter;
  filters.querySelectorAll('button').forEach(item=>item.classList.toggle('active',item===button));
  const url=new URL(location.href);activeFilter==='all'?url.searchParams.delete('category'):url.searchParams.set('category',activeFilter);history.replaceState({},'',url);
  renderArticles();
});
search.addEventListener('input',()=>renderArticles());
loadMore.addEventListener('click',()=>{visibleLimit+=18;renderArticles(false);});
document.addEventListener('keydown',event=>{if((event.metaKey||event.ctrlKey)&&event.key.toLowerCase()==='k'){event.preventDefault();search.focus();}});

const root=document.documentElement;
const themeButton=document.querySelector('#themeToggle');
const savedTheme=localStorage.getItem('hacksrelease-theme');
if(savedTheme)root.dataset.theme=savedTheme;
function syncTheme(){const light=root.dataset.theme==='light';document.querySelector('.sun').style.display=light?'block':'none';document.querySelector('.moon').style.display=light?'none':'block';themeButton.setAttribute('aria-label',light?'Switch to dark theme':'Switch to light theme');}
themeButton.addEventListener('click',()=>{root.dataset.theme=root.dataset.theme==='dark'?'light':'dark';localStorage.setItem('hacksrelease-theme',root.dataset.theme);syncTheme();});syncTheme();

const menuButton=document.querySelector('#menuButton');const nav=document.querySelector('#primaryNav');
menuButton.addEventListener('click',()=>{const open=nav.classList.toggle('open');menuButton.setAttribute('aria-expanded',open);});
nav.addEventListener('click',()=>{nav.classList.remove('open');menuButton.setAttribute('aria-expanded','false');});
const progress=document.querySelector('#readingProgress');addEventListener('scroll',()=>{const max=document.documentElement.scrollHeight-innerHeight;progress.style.width=`${max?scrollY/max*100:0}%`;},{passive:true});

let observer;
function observeReveals(){if(!('IntersectionObserver'in window)){document.querySelectorAll('.reveal').forEach(element=>element.classList.add('visible'));return;}if(!observer)observer=new IntersectionObserver(entries=>entries.forEach(entry=>{if(entry.isIntersecting){entry.target.classList.add('visible');observer.unobserve(entry.target);}}),{threshold:.1});document.querySelectorAll('.reveal:not(.visible)').forEach(element=>observer.observe(element));}

document.querySelectorAll('[data-filter-link]').forEach(button=>button.addEventListener('click',()=>{activeFilter=button.dataset.filterLink;filters.querySelectorAll('button').forEach(item=>item.classList.toggle('active',item.dataset.filter===activeFilter));renderArticles();document.querySelector('#latest').scrollIntoView();}));

const form=document.querySelector('#newsletterForm');form.addEventListener('submit',event=>{event.preventDefault();const email=document.querySelector('#email');const note=document.querySelector('#formNote');if(!email.validity.valid){note.textContent='Please enter a valid email address.';note.className='error';email.focus();return;}note.textContent=`Thanks—${email.value} has been added to the briefing preview.`;note.className='success';email.value='';});

async function initialize(){
  try{const response=await fetch('data/posts.json');if(!response.ok)throw new Error('Archive request failed');articles=await response.json();setupLead();setupFilters();renderArticles();observeReveals();}
  catch(error){grid.innerHTML='<div class="empty-state" style="grid-column:1/-1"><span>!</span><h3>Run this site through a web server</h3><p>The article archive cannot load from a local file URL. Use VS Code Live Server or deploy the site.</p></div>';loadMore.hidden=true;}
}
initialize();
