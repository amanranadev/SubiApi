json.data @checklists do |checklist|
  json.partial! "checklists/checklist", checklist: checklist
end

json.success true
