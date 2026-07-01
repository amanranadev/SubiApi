json.data @cadet_templates do |cadet_template|
  json.partial! "cadet_templates/cadet_template", cadet_template: cadet_template
end

json.success true
