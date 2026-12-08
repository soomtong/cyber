; Text objects for editors that read textobjects.scm (Helix, mitos).

; Functions

(function_definition
  body: (_)? @function.inside) @function.around

(lambda
  body: (_) @function.inside) @function.around

(infer_lambda
  body: (_) @function.inside) @function.around

; Types

(type_declaration
  body: (_)? @class.inside) @class.around

(type_declaration
  fields: (_) @class.inside) @class.around

; Parameters and arguments

(parameters
  ((_) @parameter.inside . ","? @parameter.around) @parameter.around)

(template_parameters
  ((_) @parameter.inside . ","? @parameter.around) @parameter.around)

(arguments
  ((_) @parameter.inside . ","? @parameter.around) @parameter.around)

; Initializer entries

(initializer
  ((_) @entry.inside . ","? @entry.around) @entry.around)

; Comments

(comment) @comment.inside

(comment)+ @comment.around
