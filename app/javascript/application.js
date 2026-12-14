// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import * as ActiveStorage from "@rails/activestorage"
import "controllers"

ActiveStorage.start()

// Custom Turbo Stream action: updates innerHTML while preserving scroll positions
Turbo.StreamActions.update_preserving_scroll = function () {
  this.targetElements.forEach((target) => {
    // Save scroll positions of scrollable elements by ID
    const savedById = new Map()
    target.querySelectorAll("[id]").forEach((el) => {
      if (el.scrollTop || el.scrollLeft) {
        savedById.set(el.id, { top: el.scrollTop, left: el.scrollLeft })
      }
    })

    // Save scroll positions of overflow containers by DOM index
    const overflowSelector = ".overflow-auto, .overflow-y-auto, .overflow-x-auto"
    const savedByIndex = []
    target.querySelectorAll(overflowSelector).forEach((el, i) => {
      if (el.scrollTop || el.scrollLeft) {
        savedByIndex.push({ index: i, top: el.scrollTop, left: el.scrollLeft })
      }
    })

    // Perform the update
    target.innerHTML = this.templateElement.innerHTML

    // Restore by ID (most reliable)
    savedById.forEach((pos, id) => {
      const el = document.getElementById(id)
      if (el) {
        el.scrollTop = pos.top
        el.scrollLeft = pos.left
      }
    })

    // Restore by index for non-ID overflow containers
    const newOverflow = target.querySelectorAll(overflowSelector)
    savedByIndex.forEach(({ index, top, left }) => {
      if (newOverflow[index]) {
        newOverflow[index].scrollTop = top
        newOverflow[index].scrollLeft = left
      }
    })
  })
}

// Jumping to an anchor (e.g. a notification linking to #comment_123) uses scrollIntoView, which
// also scrolls overflow-hidden ancestors like <main> and the issue layout wrapper. Those have no
// scrollbar, so the page is left shifted up with no way back (JAIT-231). After the jump, undo any
// scroll on clipped ancestors; the real scroll container keeps the anchor in view.
function resetClippedAncestorScroll() {
  const id = decodeURIComponent(location.hash.slice(1))
  const target = id && document.getElementById(id)
  if (!target) return

  for (let el = target.parentElement; el; el = el.parentElement) {
    const { overflowX, overflowY } = getComputedStyle(el)
    if (overflowY === "hidden" || overflowY === "clip") el.scrollTop = 0
    if (overflowX === "hidden" || overflowX === "clip") el.scrollLeft = 0
  }
}

function resetClippedAncestorScrollAfterJump() {
  resetClippedAncestorScroll()
  // A full page load does its native fragment scroll late; catch that pass too.
  requestAnimationFrame(resetClippedAncestorScroll)
}

document.addEventListener("turbo:load", resetClippedAncestorScrollAfterJump)
window.addEventListener("hashchange", resetClippedAncestorScrollAfterJump)
