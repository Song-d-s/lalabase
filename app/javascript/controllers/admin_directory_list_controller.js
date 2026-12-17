import { Controller } from "@hotwired/stimulus"

// The list half of an admin directory (app/views/admin/directory). The page
// holds every row; search, filters, order, columns and pages work on that
// snapshot, so the open panel and its draft survive whatever the list does.
// What a row answers to stands on the row: data-search, one data-filter-<key>
// per filter (its values, separated by spaces), data-sort and data-compact on
// a cell whose text is not what it is ordered by or summed up as.
// With server set, the page holds one page of a longer list: the server
// searches, filters and pages, and what is left here are the columns.
export default class extends Controller {
  static values = { server: Boolean }

  connect() {
    this.rows = Array.from(this.element.querySelectorAll("tbody tr"))
    this.columns = Array.from(this.element.querySelectorAll("#dir-columns input"))
    this.heads = Array.from(this.element.querySelectorAll("th[data-column]"))
    this.query = this.element.querySelector("#dir-query")
    this.filters = Array.from(this.element.querySelectorAll("#dir-filters select"))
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
    this.element.querySelectorAll(".dir-menu[open]").forEach(menu => {
      if (!menu.contains(target)) menu.open = false
    })
  }

  closeMenu() {
    const menu = this.element.querySelector(".dir-menu[open]")
    if (!menu) return
    menu.open = false
    menu.querySelector("summary").focus()
  }

  ownsEscape() {
    return !!this.element.querySelector(".dir-menu[open]")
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
    this.heads.forEach(head => this.showCell(head))
    this.rows.forEach(row => this.drawRow(row))
  }

  showCell(cell) {
    cell.hidden = !this.visible.includes(cell.dataset.column)
  }

  // The narrow list shows the same selection in a second line under the name.
  drawRow(row) {
    const cells = Array.from(row.querySelectorAll("[data-column]"))
    cells.forEach(cell => this.showCell(cell))
    row.querySelector(".dir-compact").textContent = cells.slice(1).filter(cell => !cell.hidden)
      .map(cell => cell.dataset.compact ?? cell.textContent.trim()).filter(Boolean).join(" · ")
  }

  // A saved panel brings the row as the server draws it now.
  saved({ detail: { row: fresh } }) {
    const index = this.rows.findIndex(row => row.dataset.id === fresh.dataset.id)
    if (index < 0) return
    this.rows[index].replaceWith(fresh)
    this.rows[index] = fresh
    this.drawRow(fresh)
    this.draw()
  }

  clear({ currentTarget }) {
    this.filters.find(filter => filter.dataset.filter === currentTarget.dataset.clear).value = ""
    this.filter()
    this.element.querySelector("#dir-filter-button").focus()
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
      const chip = this.element.querySelector(`[data-clear="${filter.dataset.filter}"]`)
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
    if (this.serverValue) return
    const text = this.query.value.trim().toLocaleLowerCase()
    let matches = this.rows.filter(row => {
      if (!row.dataset.search.toLocaleLowerCase().includes(text)) return false
      return this.filters.every(({ value, dataset }) => {
        return !value || row.getAttribute("data-filter-" + dataset.filter).split(" ").includes(value)
      })
    })

    const head = this.order
    if (head) {
      // Each key is read once, not twice per comparison.
      const sign = this.ascending ? 1 : -1
      const keyed = matches.map(row => {
        const cell = row.cells[head.cellIndex]
        return [cell.dataset.sort ?? cell.textContent.trim(), row]
      })
      keyed.sort(([a], [b]) => this.collator.compare(a, b) * sign)
      matches = keyed.map(([, row]) => row)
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
    this.element.querySelector(".dir-table-wrap").hidden = !total
    this.element.querySelector("#dir-empty").hidden = !!total
    this.element.querySelector("#dir-count").textContent = total === this.rows.length ? total : total + " / " + this.rows.length
    const range = this.element.querySelector("#dir-range")
    range.textContent = range.dataset.template.replace("%{first}", first + 1).replace("%{last}", first + current.length).replace("%{total}", total)
    this.drawPages(pages)
  }

  drawPages(pages) {
    const footer = this.element.querySelector(".dir-pages")
    footer.hidden = !pages
    footer.querySelector("nav").hidden = pages <= 1
    footer.querySelector('[data-step="-1"]').disabled = this.page === 1
    footer.querySelector('[data-step="1"]').disabled = this.page === pages
    const numbers = footer.querySelector("#dir-page-numbers")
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
