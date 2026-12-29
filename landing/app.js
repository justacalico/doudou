document.documentElement.classList.add('js');

const nav = document.getElementById('site-nav');

function updateNav() {
  nav.classList.toggle('scrolled', window.scrollY > 8);
}

updateNav();
window.addEventListener('scroll', updateNav, { passive: true });

const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
const reveals = document.querySelectorAll('.reveal');

if (reducedMotion || !('IntersectionObserver' in window)) {
  reveals.forEach((element) => element.classList.add('revealed'));
} else {
  const observer = new IntersectionObserver((entries) => {
    for (const entry of entries) {
      if (!entry.isIntersecting) continue;
      entry.target.classList.add('revealed');
      observer.unobserve(entry.target);
    }
  }, { rootMargin: '0px 0px -8% 0px', threshold: 0 });

  reveals.forEach((element) => observer.observe(element));
}

const faqItems = [...document.querySelectorAll('.faq-item')];

for (const item of faqItems) {
  const button = item.querySelector('.faq-question');
  button.addEventListener('click', () => {
    const shouldOpen = !item.classList.contains('open');
    for (const other of faqItems) {
      other.classList.remove('open');
      other.querySelector('.faq-question').setAttribute('aria-expanded', 'false');
    }
    if (shouldOpen) {
      item.classList.add('open');
      button.setAttribute('aria-expanded', 'true');
    }
  });
}
