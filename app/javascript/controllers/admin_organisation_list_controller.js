import { Controller } from "@hotwired/stimulus"

// The index already resolves all organisations for the AI totals. Filter that
// same snapshot locally, so the open editor and its draft survive list changes.
export default class extends Controller {
  connect() {
    this.rows = Array.from(this.element.querySelectorAll("tbody tr"))
    this.columns = Array.from(this.element.querySelectorAll("#org-columns input"))
    this.heads = Array.from(this.element.querySelectorAll("th[data-column]"))
    this.query = this.element.querySelector("#org-query")
    this.filters = Array.from(this.element.querySelectorAll("#org-filters select"))
    this.featureKeys = Array.from(this.element.querySelectorAll("#org-feature option")).map(o => o.value).filter(k => k && k !== "none")
    this.page = 1
    this.collator = new Intl.Collator(this.element.closest("[lang]").lang, { numeric: true, sensitivity: "base" })
    this.loadColumns()
    this.applyColumns()
    this.draw()
  }

  toggleMenu({ currentTarget }) {
    if (currentTarget.open) this.dismiss({ target: currentTarget })
  }

  dismiss({ target }) {
    this.element.querySelectorAll(".org-menu[open]").forEach(menu => {
      if (!menu.contains(target)) menu.open = false
    })
  }

  closeMenu() {
    const menu = this.element.querySelector(".org-menu[open]")
    if (!menu) return
    menu.open = false
    menu.querySelector("summary").focus()
  }

  ownsEscape() {
    return !!this.element.querySelector(".org-menu[open]")
  }

  escape(event) {
    if (!this.ownsEscape()) return
    event.preventDefault()
    this.closeMenu()
  }

  loadColumns() {
    try {
      const keys = JSON.parse(localStorage.getItem(this.element.dataset.storageKey))
      if (!Array.isArray(keys) || !keys.includes("name")) return
      this.columns.forEach(column => { column.checked = keys.includes(column.value) })
    } catch { /* Storage may be disabled. The server renders the defaults. */ }
  }

  resetColumns() {
    this.columns.forEach(column => { column.checked = column.defaultChecked })
    this.changeColumns()
  }

  changeColumns() {
    this.applyColumns()
    try {
      localStorage.setItem(this.element.dataset.storageKey, JSON.stringify(this.visible))
    } catch { /* Keep the current selection even without storage. */ }
    if (this.order?.hidden) this.sortBy(null)
  }

  applyColumns() {
    this.visible = this.columns.filter(column => column.checked).map(column => column.value)
    this.element.querySelectorAll("[data-column]").forEach(cell => {
      cell.hidden = !this.visible.includes(cell.dataset.column)
    })
    this.rows.forEach(row => this.compact(row))
  }

  // The narrow list shows the same selection in a second line under the name.
  compact(row) {
    const line = row.querySelector(".org-compact")
    const features = this.features(row)
    line.textContent = this.visible.slice(1).map(key => {
      const cell = row.querySelector(`[data-column="${key}"]`)
      if (key === "members") return line.dataset.members
      if (key === "features" && !features.length) return this.element.dataset.emptyCompact
      if (key === "features" && features.length > 1) {
        return this.element.dataset.featureCount.replace("%{count}", features.length)
      }
      if (this.featureKeys.includes(key)) return this.label(key) + " " + cell.textContent
      return cell.textContent
    }).join(" · ")
  }

  label(key) {
    return this.heads.find(th => th.dataset.column === key).textContent.trim()
  }

  features(row) {
    return row.dataset.features.split(" ").filter(Boolean)
  }

  saved({ detail: { id, features } }) {
    const row = this.rows.find(r => r.dataset.id === id)
    if (!row) return
    row.dataset.features = features
    const active = this.features(row)
    const { enabled, disabled, emptyFeatures } = this.element.dataset
    this.featureKeys.forEach(key => {
      row.querySelector(`[data-column="${key}"]`).textContent = active.includes(key) ? enabled : disabled
    })
    row.querySelector('[data-column="features"]').textContent = active.map(k => this.label(k)).join(", ") || emptyFeatures
    this.compact(row)
    this.draw()
  }

  clear({ currentTarget }) {
    this.element.querySelector("#org-" + currentTarget.dataset.clear).value = ""
    this.filter()
    this.element.querySelector("#org-filter-button").focus()
  }

  reset() {
    this.query.value = ""
    this.resetFilters()
    this.query.focus()
  }

  resetFilters() {
    this.filters.forEach(filter => { filter.value = "" })
    this.filter()
  }

  filter() {
    this.page = 1
    this.filters.forEach(filter => {
      const chip = this.element.querySelector(`[data-clear="${filter.id.slice(4)}"]`)
      chip.querySelector("span").textContent = filter.labels[0].querySelector("span").textContent + " · " + filter.selectedOptions[0].text
      chip.hidden = !filter.value
    })
    this.draw()
  }

  sort({ currentTarget }) {
    this.sortBy(currentTarget.closest("th"))
  }

  sortBy(head) {
    this.ascending = this.order !== head || !this.ascending
    this.order = head
    this.heads.forEach(th => {
      th.removeAttribute("aria-sort")
      th.querySelector("i").className = "bi"
    })
    if (head) {
      head.setAttribute("aria-sort", this.ascending ? "ascending" : "descending")
      head.querySelector("i").classList.add(this.ascending ? "bi-arrow-up" : "bi-arrow-down")
    }
    this.page = 1
    this.draw()
  }

  draw() {
    const [source, feature] = this.filters.map(select => select.value)
    const text = this.query.value.trim().toLocaleLowerCase()
    const matches = this.rows.filter(row => {
      const data = row.dataset
      if (!data.name.toLocaleLowerCase().includes(text)) return false
      if (source && (source === "broken" ? data.broken !== "true" : data.source !== source)) return false
      return !feature || (feature === "none" ? !data.features : this.features(row).includes(feature))
    })

    const head = this.order
    if (head) {
      const key = row => head.dataset.column === "created" ? row.dataset.created : row.cells[head.cellIndex].textContent
      matches.sort((a, b) => this.collator.compare(key(a), key(b)) * (this.ascending ? 1 : -1))
    }

    const total = matches.length
    const pageSize = 10
    const pages = Math.ceil(total / pageSize)
    this.page = Math.max(1, Math.min(this.page, pages))
    const first = (this.page - 1) * pageSize
    const current = matches.slice(first, first + pageSize)
    this.rows.forEach(row => { row.hidden = true })
    current.forEach(row => { row.hidden = false })
    this.element.querySelector("tbody").append(...current)
    this.element.querySelector(".org-table-wrap").hidden = !total
    this.element.querySelector("#org-empty").hidden = !!total
    this.element.querySelector("#org-count").textContent = total === this.rows.length ? total : total + " / " + this.rows.length
    const range = this.element.querySelector("#org-range")
    range.textContent = range.dataset.template.replace("%{first}", first + 1).replace("%{last}", first + current.length).replace("%{total}", total)
    this.drawPages(pages)
  }

  drawPages(pages) {
    const footer = this.element.querySelector(".org-pages")
    footer.hidden = !pages
    footer.querySelector("nav").hidden = pages <= 1
    footer.querySelector('[data-step="-1"]').disabled = this.page === 1
    footer.querySelector('[data-step="1"]').disabled = this.page === pages
    const numbers = footer.querySelector("#org-page-numbers")
    numbers.replaceChildren()
    const start = Math.max(1, Math.min(this.page - 2, pages - 4))
    for (let i = start; i <= Math.min(pages, start + 4); i++) {
      const button = document.createElement("button")
      button.type = "button"
      button.textContent = i
      button.dataset.page = i
      if (i === this.page) button.setAttribute("aria-current", "page")
      numbers.append(button)
    }
  }

  paginate(event) {
    const button = event.target.closest("button")
    if (!button) return
    this.page = Number(button.dataset.page) || this.page + Number(button.dataset.step)
    this.draw()
    this.element.querySelector('[aria-current="page"]').focus({ preventScroll: true })
  }
}
