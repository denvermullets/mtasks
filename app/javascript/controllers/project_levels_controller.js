import { Controller } from "@hotwired/stimulus";

// Drill-in for the shared project options partial: swaps the visible level between the
// first level, the teams list and one team's projects. Independent of the host picker.
export default class extends Controller {
  connect() {
    this.boundPick = (event) => {
      if (event.target.closest(".project-option")) setTimeout(() => this.show("root"), 0);
    };
    this.element.addEventListener("click", this.boundPick);
  }

  disconnect() {
    this.element.removeEventListener("click", this.boundPick);
  }

  open(event) {
    event.stopPropagation();
    this.show(event.currentTarget.dataset.projectLevelsOpen);
  }

  reset() {
    this.show("root");
  }

  show(level) {
    this.element.querySelectorAll("[data-project-level]").forEach((el) => {
      el.classList.toggle("hidden", el.dataset.projectLevel !== level);
    });
    this.element.querySelectorAll("[data-project-levels-root-only]").forEach((el) => {
      el.classList.toggle("hidden", level !== "root");
    });
    this.dispatch("changed", { detail: { level } });
  }
}
