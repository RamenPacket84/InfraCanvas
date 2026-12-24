(() => {
  const menu = document.querySelector(".menu-toggle");
  const nav = document.getElementById("site-nav");
  const narrow = window.matchMedia("(max-width: 820px)");
  const setMenu = (open) => {
    menu.hidden = !narrow.matches;
    menu.setAttribute("aria-expanded", String(open));
    nav.hidden = narrow.matches && !open;
  };
  setMenu(false);
  narrow.addEventListener("change", () => setMenu(false));
  menu.addEventListener("click", () => setMenu(nav.hidden));
  nav.addEventListener("click", (event) => {
    if (event.target.closest("a")) setMenu(false);
  });
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && !nav.hidden && narrow.matches) {
      setMenu(false);
      menu.focus();
    }
  });
  const header = menu.closest("header");
  const closeOutside = (event) => {
    if (!header.contains(event.target) && narrow.matches && !nav.hidden) setMenu(false);
  };
  document.addEventListener("click", closeOutside);
  document.addEventListener("focusin", closeOutside);
})();

(() => {
  const thumbButtons = Array.from(document.querySelectorAll(".thumb-btn"));
  const stageTrigger = document.getElementById("stage-trigger");
  const stageSource = document.getElementById("stage-source");
  const stageImage = document.getElementById("stage-image");
  const stageCaption = document.getElementById("stage-caption");
  const stageExpand = document.getElementById("stage-expand");

  const dialog = document.querySelector(".lightbox");
  const lightboxSource = document.getElementById("lightbox-source");
  const lightboxImage = document.getElementById("lightbox-image");
  const lightboxCaption = document.getElementById("lightbox-caption");
  const lightboxCounter = document.getElementById("lightbox-counter");
  const prevButton = document.getElementById("lightbox-prev");
  const nextButton = document.getElementById("lightbox-next");
  const closeButton = dialog ? dialog.querySelector(".lightbox-close") : null;

  const slides = thumbButtons.map((btn) => ({
    src: btn.dataset.src || "",
    webp: btn.dataset.webp || "",
    width: Number(btn.dataset.width) || 1600,
    height: Number(btn.dataset.height) || 938,
    title: btn.dataset.title || "",
    desc: btn.dataset.desc || "",
    alt: btn.dataset.alt || "",
  }));

  if (!slides.length) {
    return;
  }

  let currentIndex = 0;

  const setStage = (index, focusTab = false) => {
    const safeIndex = (index + slides.length) % slides.length;
    const slide = slides[safeIndex];
    currentIndex = safeIndex;

    thumbButtons.forEach((btn, idx) => {
      const active = idx === safeIndex;
      btn.setAttribute("aria-selected", String(active));
      btn.tabIndex = active ? 0 : -1;
      if (active && focusTab) {
        btn.focus();
      }
    });

    if (stageSource) {
      if (slide.webp) {
        stageSource.srcset = slide.webp;
      } else {
        stageSource.removeAttribute("srcset");
      }
    }
    if (stageImage) {
      stageImage.src = slide.src;
      stageImage.width = slide.width;
      stageImage.height = slide.height;
      stageImage.alt = slide.alt;
    }
    if (stageTrigger) {
      stageTrigger.href = slide.src;
      stageTrigger.dataset.index = String(safeIndex);
      stageTrigger.setAttribute("aria-label", `Open full-size screenshot: ${slide.title}`);
    }
    if (stageCaption) {
      stageCaption.textContent = "";
      const strong = document.createElement("strong");
      strong.textContent = slide.title;
      stageCaption.append(strong, ` — ${slide.desc}`);
    }
  };

  thumbButtons.forEach((btn, idx) => {
    btn.addEventListener("click", () => setStage(idx));
    btn.addEventListener("keydown", (event) => {
      let next = -1;
      if (event.key === "ArrowRight" || event.key === "ArrowDown") {
        next = (idx + 1) % slides.length;
      } else if (event.key === "ArrowLeft" || event.key === "ArrowUp") {
        next = (idx - 1 + slides.length) % slides.length;
      } else if (event.key === "Home") {
        next = 0;
      } else if (event.key === "End") {
        next = slides.length - 1;
      }
      if (next !== -1) {
        event.preventDefault();
        setStage(next, true);
      }
    });
  });

  const exampleSwitch = document.querySelector(".example-switch");
  const choices = Array.from(exampleSwitch.querySelectorAll("button"));
  const pictures = choices.map((btn) => document.getElementById(btn.getAttribute("aria-controls")));
  const showExample = (index) => {
    choices.forEach((btn, i) => {
      btn.setAttribute("aria-pressed", String(index === i));
      pictures[i].hidden = index !== i;
    });
  };
  choices.forEach((button, i) => button.addEventListener("click", () => showExample(i)));
  showExample(0);
  exampleSwitch.hidden = false;

  if (!dialog || typeof dialog.showModal !== "function") {
    return;
  }

  const examples = pictures.map((link, i) => {
    const image = link.querySelector("img");
    return {
      src: link.href,
      title: "ThreeTier · " + choices[i].textContent,
      desc: image.alt,
      alt: image.alt,
      width: Number(image.getAttribute("width")),
      height: Number(image.getAttribute("height")),
    };
  });

  let collection = slides;
  let lightboxIndex = 0;

  const renderLightbox = (index) => {
    const safeIndex = (index + collection.length) % collection.length;
    const slide = collection[safeIndex];
    lightboxIndex = safeIndex;

    if (lightboxSource) {
      if (slide.webp) {
        lightboxSource.srcset = slide.webp;
      } else {
        lightboxSource.removeAttribute("srcset");
      }
    }
    if (lightboxImage) {
      lightboxImage.src = slide.src;
      lightboxImage.width = slide.width;
      lightboxImage.height = slide.height;
      lightboxImage.alt = slide.alt;
    }
    if (lightboxCaption) {
      lightboxCaption.textContent = `${slide.title} — ${slide.desc}`;
    }
    if (lightboxCounter) {
      lightboxCounter.textContent = `${safeIndex + 1} / ${collection.length}`;
    }
  };

  const openLightbox = (index, images = slides) => {
    collection = images;
    renderLightbox(index);
    dialog.showModal();
  };

  pictures.forEach((link, index) => {
    link.setAttribute("aria-haspopup", "dialog");
    link.addEventListener("click", (event) => {
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      openLightbox(index, examples);
    });
  });

  const clearLightbox = () => {
    if (lightboxSource) lightboxSource.removeAttribute("srcset");
    if (lightboxImage) {
      lightboxImage.removeAttribute("src");
      lightboxImage.alt = "";
    }
    if (lightboxCaption) lightboxCaption.textContent = "";
  };

  if (stageTrigger) {
    stageTrigger.addEventListener("click", (event) => {
      event.preventDefault();
      openLightbox(currentIndex);
    });
  }

  if (stageExpand) {
    stageExpand.addEventListener("click", () => openLightbox(currentIndex));
  }

  if (prevButton) {
    prevButton.addEventListener("click", () => renderLightbox(lightboxIndex - 1));
  }

  if (nextButton) {
    nextButton.addEventListener("click", () => renderLightbox(lightboxIndex + 1));
  }

  if (closeButton) {
    closeButton.addEventListener("click", () => dialog.close());
  }

  dialog.addEventListener("click", (event) => {
    if (event.target === dialog) {
      dialog.close();
    }
  });

  dialog.addEventListener("keydown", (event) => {
    if (event.key === "ArrowLeft") {
      event.preventDefault();
      renderLightbox(lightboxIndex - 1);
    } else if (event.key === "ArrowRight") {
      event.preventDefault();
      renderLightbox(lightboxIndex + 1);
    }
  });

  dialog.addEventListener("close", clearLightbox);
})();
